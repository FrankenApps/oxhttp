//! Keeps the certificate check of the platform from delaying timeouts, cancellation and other
//! requests: it blocks its thread, for seconds if it looks up revoked certificates online.
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::task::{Context, Poll};

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{DigitallySignedStruct, SignatureScheme};
use tokio::task::{block_in_place, spawn_blocking};
use tokio_util::task::AbortOnDropHandle;
use tower_layer::Layer;
use tower_service::Service;

use crate::utils::logger;

/// A verifier that announces to the runtime that it blocks, so that the other tasks of the
/// thread continue on another one. Panics on a runtime with a single thread.
#[derive(Debug)]
pub(crate) struct BlockingVerifier(pub(crate) Arc<dyn ServerCertVerifier>);

impl ServerCertVerifier for BlockingVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        block_in_place(|| {
            self.0
                .verify_server_cert(end_entity, intermediates, server_name, ocsp_response, now)
        })
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.0.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.0.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.0.supported_verify_schemes()
    }
}

/// Opens each connection of a client in a task of its own, because a request cannot observe
/// its timeouts or its cancellation while the task it runs in is blocked.
///
/// Does not apply to HTTP/3, see [`drop_in_background`].
#[derive(Clone)]
pub(crate) struct ConnectInTask {
    /// The logger of the client, which the tasks do not inherit.
    pub(crate) logger_id: Option<u32>,
}

impl<S> Layer<S> for ConnectInTask {
    type Service = ConnectInTaskService<S>;

    fn layer(&self, inner: S) -> Self::Service {
        ConnectInTaskService {
            inner,
            logger_id: self.logger_id,
        }
    }
}

/// The connector that [`ConnectInTask`] creates.
#[derive(Clone)]
pub(crate) struct ConnectInTaskService<S> {
    /// The connector that opens the connections.
    inner: S,
    /// See [`ConnectInTask::logger_id`].
    logger_id: Option<u32>,
}

/// The error type of connectors.
type BoxError = Box<dyn std::error::Error + Send + Sync>;

impl<S, R> Service<R> for ConnectInTaskService<S>
where
    S: Service<R, Error = BoxError>,
    S::Response: Send + 'static,
    S::Future: Send + 'static,
{
    type Response = S::Response;
    type Error = BoxError;
    type Future = Pin<Box<dyn Future<Output = Result<S::Response, BoxError>> + Send>>;

    fn poll_ready(&mut self, cx: &mut Context<'_>) -> Poll<Result<(), BoxError>> {
        self.inner.poll_ready(cx)
    }

    /// Opens a connection. Dropping the future aborts it, but not a running check.
    fn call(&mut self, request: R) -> Self::Future {
        let connection = logger::scope(self.logger_id, self.inner.call(request));
        let task = AbortOnDropHandle::new(tokio::spawn(connection));
        Box::pin(async move { task.await? })
    }
}

/// Runs `future`, but if `enabled`, does not wait until it is dropped.
///
/// Dropping an HTTP/3 request that is connecting blocks until the certificate check ends:
/// quinn locks the connection for both.
pub(crate) fn drop_in_background<F>(future: F, enabled: bool) -> DropInBackground<F>
where
    F: Future + Send + 'static,
{
    DropInBackground {
        future: Some(Box::pin(future)),
        enabled,
    }
}

/// The future returned by [`drop_in_background`].
pub(crate) struct DropInBackground<F: Future + Send + 'static> {
    /// The future to run; only `None` while dropping.
    future: Option<Pin<Box<F>>>,
    /// Whether to drop `future` on another thread.
    enabled: bool,
}

impl<F: Future + Send + 'static> Future for DropInBackground<F> {
    type Output = F::Output;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<F::Output> {
        let future = self.future.as_mut().expect("polled after it was dropped");
        future.as_mut().poll(cx)
    }
}

impl<F: Future + Send + 'static> Drop for DropInBackground<F> {
    fn drop(&mut self) {
        if self.enabled {
            let future = self.future.take();
            spawn_blocking(move || drop(future));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[cfg(feature = "http3")]
    use std::future::IntoFuture;
    use std::net::TcpListener;
    use std::time::{Duration, Instant};

    use rustls::pki_types::pem::PemObject;
    use rustls::pki_types::PrivateKeyDer;

    use crate::api::client::{RootCertSource, TlsSettings};
    use crate::api::http::HttpVersionPref;
    use crate::utils::tls::{config_with_verifier, crypto_provider};

    /// How long [`SlowVerifier`] blocks.
    const CHECK: Duration = Duration::from_secs(3);
    /// The timeout of the requests.
    const TIMEOUT: Duration = Duration::from_millis(100);
    /// The latest time at which an operation with [`TIMEOUT`] counts as on time.
    const ON_TIME: Duration = Duration::from_millis(1500);

    /// Accepts every certificate after blocking for the given time.
    #[derive(Debug)]
    struct SlowVerifier(Duration);

    impl ServerCertVerifier for SlowVerifier {
        fn verify_server_cert(
            &self,
            _: &CertificateDer<'_>,
            _: &[CertificateDer<'_>],
            _: &ServerName<'_>,
            _: &[u8],
            _: UnixTime,
        ) -> Result<ServerCertVerified, rustls::Error> {
            std::thread::sleep(self.0);
            Ok(ServerCertVerified::assertion())
        }

        fn verify_tls12_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, rustls::Error> {
            Ok(HandshakeSignatureValid::assertion())
        }

        fn verify_tls13_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, rustls::Error> {
            Ok(HandshakeSignatureValid::assertion())
        }

        fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
            crypto_provider()
                .signature_verification_algorithms
                .supported_schemes()
        }
    }

    /// Returns a builder for a client whose certificate checks block for `check`.
    fn client(check: Duration, version: HttpVersionPref) -> reqwest::ClientBuilder {
        let settings = TlsSettings {
            root_cert_source: RootCertSource::Platform,
            trusted_root_certificates: vec![],
            verify_certificates: true,
            certificate_pins: vec![],
            client_certificate: None,
            min_tls_version: None,
            max_tls_version: None,
            sni: true,
        };
        let verifier = Arc::new(BlockingVerifier(Arc::new(SlowVerifier(check))));
        let config = config_with_verifier(verifier, crypto_provider(), &settings, version);
        reqwest::Client::builder()
            .no_proxy()
            .tls_backend_preconfigured(config.unwrap())
            .connector_layer(ConnectInTask { logger_id: None })
    }

    /// Returns the configuration of a server with the certificate of the WebSocket fixtures.
    fn server_config() -> rustls::ServerConfig {
        let certificate = include_bytes!("../../../test/fixtures/websocket/server.pem");
        let key = include_bytes!("../../../test/fixtures/websocket/server.key");
        rustls::ServerConfig::builder_with_provider(crypto_provider())
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(
                vec![CertificateDer::from_pem_slice(certificate).unwrap()],
                PrivateKeyDer::from_pem_slice(key).unwrap(),
            )
            .unwrap()
    }

    /// Starts a server that answers one HTTP/1.1 request per connection and returns its URL.
    /// It runs on threads of its own, which blocked tasks do not affect.
    fn start_server() -> String {
        let config = Arc::new(server_config());
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("https://{}", listener.local_addr().unwrap());
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let tls = rustls::ServerConnection::new(config.clone()).unwrap();
                std::thread::spawn(move || {
                    use std::io::{Read, Write};
                    let mut stream = rustls::StreamOwned::new(tls, stream.unwrap());
                    // Fails if the client gives up.
                    if stream.read(&mut [0; 4096]).is_ok() {
                        let _ = stream.write_all(b"HTTP/1.1 204 No Content\r\n\r\n");
                    }
                });
            }
        });
        url
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn times_out_during_a_check() {
        let url = start_server();
        let builder = || client(CHECK, HttpVersionPref::Http11);
        for client in [
            builder().timeout(TIMEOUT),
            builder().connect_timeout(TIMEOUT),
        ] {
            let client = client.build().unwrap();
            let start = Instant::now();
            let error = client.get(&url).send().await.unwrap_err();
            assert!(error.is_timeout(), "{error:?}");
            assert!(start.elapsed() < ON_TIME, "{:?}", start.elapsed());
        }
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn can_be_cancelled_during_a_check() {
        let url = start_server();
        let client = client(CHECK, HttpVersionPref::Http11).build().unwrap();
        let start = Instant::now();
        let request = tokio::time::timeout(TIMEOUT, client.get(&url).send());
        assert!(request.await.is_err());
        assert!(start.elapsed() < ON_TIME, "{:?}", start.elapsed());
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn sends_other_requests_during_checks() {
        let url = start_server();
        let slow = client(CHECK, HttpVersionPref::Http11).build().unwrap();
        let requests: Vec<_> = (0..4)
            .map(|_| tokio::spawn(slow.get(&url).send()))
            .collect();
        tokio::time::sleep(TIMEOUT).await;

        let fast = client(Duration::ZERO, HttpVersionPref::Http11);
        let start = Instant::now();
        let response = fast.build().unwrap().get(&url).send().await.unwrap();
        assert_eq!(response.status(), 204);
        assert!(start.elapsed() < ON_TIME, "{:?}", start.elapsed());

        for request in requests {
            assert_eq!(request.await.unwrap().unwrap().status(), 204);
        }
    }

    #[cfg(feature = "http3")]
    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn times_out_during_a_check_over_http3() {
        let mut config = server_config();
        config.alpn_protocols = vec![b"h3".to_vec()];
        let config = quinn::crypto::rustls::QuicServerConfig::try_from(config).unwrap();
        let config = quinn::ServerConfig::with_crypto(Arc::new(config));
        let server = quinn::Endpoint::server(config, "127.0.0.1:0".parse().unwrap()).unwrap();
        let url = format!("https://{}", server.local_addr().unwrap());
        tokio::spawn(async move {
            while let Some(connection) = server.accept().await {
                tokio::spawn(connection.into_future());
            }
        });

        let client = client(CHECK, HttpVersionPref::Http3)
            .http3_prior_knowledge()
            .timeout(TIMEOUT)
            .build()
            .unwrap();
        let start = Instant::now();
        let request = client.get(&url).version(reqwest::Version::HTTP_3);
        let error = drop_in_background(request.send(), true).await.unwrap_err();
        assert!(error.is_timeout(), "{error:?}");
        assert!(start.elapsed() < ON_TIME, "{:?}", start.elapsed());
    }
}

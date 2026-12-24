//! TLS servers for the unit tests.
#[cfg(feature = "http3")]
use std::sync::Arc;

use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer};

use crate::utils::tls::crypto_provider;

/// Returns the configuration of a server with the certificate of the WebSocket fixtures.
pub(crate) fn server_config() -> rustls::ServerConfig {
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

/// Returns a server that accepts QUIC connections for HTTP/3, and its URL.
#[cfg(feature = "http3")]
pub(crate) fn quic_server() -> (quinn::Endpoint, String) {
    let mut config = server_config();
    config.alpn_protocols = vec![b"h3".to_vec()];
    let config = quinn::crypto::rustls::QuicServerConfig::try_from(config).unwrap();
    let mut config = quinn::ServerConfig::with_crypto(Arc::new(config));
    let mut transport = quinn::TransportConfig::default();
    // Only the client shall limit what the server sends.
    transport.send_window(64 * 1024 * 1024);
    config.transport_config(Arc::new(transport));
    let server = quinn::Endpoint::server(config, "127.0.0.1:0".parse().unwrap()).unwrap();
    let url = format!("https://{}", server.local_addr().unwrap());
    (server, url)
}

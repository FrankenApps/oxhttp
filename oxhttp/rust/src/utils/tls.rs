//! Trusting the platform roots plus custom roots on Android, where
//! `rustls-platform-verifier` cannot load extra roots and reqwest refuses
//! `tls_certs_merge` with the platform verifier.

use std::sync::Arc;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::WebPkiServerVerifier;
use rustls::crypto::CryptoProvider;
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, ServerName, UnixTime};
use rustls::{CertificateError, DigitallySignedStruct, RootCertStore, SignatureScheme};

use crate::api::client::{TlsSettings, TlsVersion};
use crate::api::error::OxHttpError;
use crate::api::http::HttpVersionPref;

/// Accepts a server certificate if `primary` (the platform verifier) or
/// `extra` (a verifier for the custom roots) accepts it.
#[derive(Debug)]
pub(crate) struct EitherVerifier {
    /// The verifier tried first.
    primary: Arc<dyn ServerCertVerifier>,
    /// The verifier for the custom roots, also used for handshake signatures.
    extra: Arc<WebPkiServerVerifier>,
}

impl ServerCertVerifier for EitherVerifier {
    /// Returns the error of `extra` unless it only failed to know the issuer,
    /// because it then says more (e.g. a wrong host name) than the platform.
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let primary_error = match self.primary.verify_server_cert(
            end_entity,
            intermediates,
            server_name,
            ocsp_response,
            now,
        ) {
            Ok(verified) => return Ok(verified),
            Err(e) => e,
        };
        self.extra
            .verify_server_cert(end_entity, intermediates, server_name, ocsp_response, now)
            .map_err(|extra_error| match extra_error {
                rustls::Error::InvalidCertificate(CertificateError::UnknownIssuer) => primary_error,
                other => other,
            })
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.extra.verify_tls12_signature(message, cert, dss)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        self.extra.verify_tls13_signature(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.extra.supported_verify_schemes()
    }
}

/// Returns the crypto provider reqwest uses: the process default if one is
/// installed, else aws-lc-rs.
pub(crate) fn crypto_provider() -> Arc<CryptoProvider> {
    CryptoProvider::get_default()
        .cloned()
        .unwrap_or_else(|| Arc::new(rustls::crypto::aws_lc_rs::default_provider()))
}

/// Creates a verifier accepting what `primary` accepts plus certificates
/// issued by the roots in the PEM documents `extra_roots`.
fn either_verifier(
    primary: Arc<dyn ServerCertVerifier>,
    provider: Arc<CryptoProvider>,
    extra_roots: &[Vec<u8>],
) -> Result<EitherVerifier, OxHttpError> {
    let error = |e: &dyn std::fmt::Debug| {
        OxHttpError::OxHttpUnknownError(format!("Error adding trusted certificate: {e:?}"))
    };
    let mut roots = RootCertStore::empty();
    for pem in extra_roots {
        for cert in CertificateDer::pem_slice_iter(pem) {
            roots
                .add(cert.map_err(|e| error(&e))?)
                .map_err(|e| error(&e))?;
        }
    }
    let extra = WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider)
        .build()
        .map_err(|e| error(&e))?;
    Ok(EitherVerifier { primary, extra })
}

/// Builds the rustls configuration reqwest would build from `tls_settings`
/// and `version_pref`, except that server certificates are verified by
/// `primary` or, failing that, against the PEM roots in
/// `tls_settings.trusted_root_certificates`.
///
/// reqwest derives the HTTP/3 configuration from this one, replacing the ALPN.
pub(crate) fn either_verifier_config(
    primary: Arc<dyn ServerCertVerifier>,
    provider: Arc<CryptoProvider>,
    tls_settings: &TlsSettings,
    version_pref: HttpVersionPref,
) -> Result<rustls::ClientConfig, OxHttpError> {
    let error = |e: &dyn std::fmt::Debug| OxHttpError::OxHttpUnknownError(format!("{e:?}"));

    let verifier = either_verifier(
        primary,
        provider.clone(),
        &tls_settings.trusted_root_certificates,
    )?;

    let versions: Vec<_> = rustls::ALL_VERSIONS
        .iter()
        .copied()
        .filter(|v| {
            let rank = |version: &TlsVersion| match version {
                TlsVersion::Tls1_2 => 2,
                TlsVersion::Tls1_3 => 3,
            };
            let own = match v.version {
                rustls::ProtocolVersion::TLSv1_2 => 2,
                _ => 3,
            };
            tls_settings
                .min_tls_version
                .as_ref()
                .is_none_or(|min| own >= rank(min))
                && tls_settings
                    .max_tls_version
                    .as_ref()
                    .is_none_or(|max| own <= rank(max))
        })
        .collect();

    let builder = rustls::ClientConfig::builder_with_provider(provider)
        .with_protocol_versions(&versions)
        .map_err(|e| error(&e))?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(verifier));

    let mut config = match &tls_settings.client_certificate {
        None => builder.with_no_client_auth(),
        Some(identity) => {
            let chain = CertificateDer::pem_slice_iter(&identity.certificate)
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| error(&e))?;
            let key =
                PrivateKeyDer::from_pem_slice(&identity.private_key).map_err(|e| error(&e))?;
            builder
                .with_client_auth_cert(chain, key)
                .map_err(|e| error(&e))?
        }
    };

    config.enable_sni = tls_settings.sni;
    // The same protocols reqwest offers for the preference.
    config.alpn_protocols = match version_pref {
        HttpVersionPref::Http10 | HttpVersionPref::Http11 => vec![b"http/1.1".to_vec()],
        HttpVersionPref::Http2 => vec![b"h2".to_vec()],
        HttpVersionPref::Http3 => vec![],
        HttpVersionPref::All => vec![b"h2".to_vec(), b"http/1.1".to_vec()],
    };
    Ok(config)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The CA of the WebSocket test fixtures, valid until 2036.
    const CA: &[u8] = include_bytes!("../../../test/fixtures/websocket/ca.pem");
    /// A server certificate for `localhost` signed by [`CA`], valid until 2029.
    const SERVER: &[u8] = include_bytes!("../../../test/fixtures/websocket/server.pem");

    /// Returns the crypto provider and a verifier trusting the Mozilla roots,
    /// which stands in for the platform verifier.
    fn mozilla() -> (Arc<CryptoProvider>, Arc<dyn ServerCertVerifier>) {
        let provider = Arc::new(rustls::crypto::aws_lc_rs::default_provider());
        let mut roots = RootCertStore::empty();
        roots.add_parsable_certificates(webpki_root_certs::TLS_SERVER_ROOT_CERTS.iter().cloned());
        let verifier =
            WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider.clone())
                .build()
                .unwrap();
        (provider, verifier)
    }

    /// Verifies [`SERVER`] for `name`, trusting the Mozilla roots and `extra_root`.
    fn verify(name: &str, extra_root: &[u8]) -> Result<ServerCertVerified, rustls::Error> {
        let (provider, primary) = mozilla();
        let verifier = either_verifier(primary, provider, &[extra_root.to_vec()]).unwrap();
        verifier.verify_server_cert(
            &CertificateDer::from_pem_slice(SERVER).unwrap(),
            &[],
            &ServerName::try_from(name.to_owned()).unwrap(),
            &[],
            UnixTime::now(),
        )
    }

    #[test]
    fn accepts_a_certificate_of_the_extra_roots() {
        assert!(verify("localhost", CA).is_ok());
    }

    #[test]
    fn rejects_a_certificate_neither_verifier_trusts() {
        // The server certificate is no anchor for itself: it names another issuer.
        assert_eq!(
            verify("localhost", SERVER).unwrap_err(),
            rustls::Error::InvalidCertificate(CertificateError::UnknownIssuer)
        );
    }

    #[test]
    fn reports_a_wrong_host_name_instead_of_an_unknown_issuer() {
        let error = verify("example.com", CA).unwrap_err();
        assert!(
            matches!(
                error,
                rustls::Error::InvalidCertificate(
                    CertificateError::NotValidForName
                        | CertificateError::NotValidForNameContext { .. }
                )
            ),
            "{error:?}"
        );
    }

    #[test]
    fn builds_a_config_with_the_protocols_of_the_settings() {
        let (provider, primary) = mozilla();
        let settings = TlsSettings {
            root_cert_source: crate::api::client::RootCertSource::Platform,
            trusted_root_certificates: vec![CA.to_vec()],
            verify_certificates: true,
            client_certificate: None,
            min_tls_version: Some(TlsVersion::Tls1_3),
            max_tls_version: None,
            sni: false,
        };
        let config =
            either_verifier_config(primary, provider, &settings, HttpVersionPref::Http11).unwrap();
        assert_eq!(config.alpn_protocols, vec![b"http/1.1".to_vec()]);
        assert!(!config.enable_sni);
    }
}

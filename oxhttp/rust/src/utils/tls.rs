//! Certificate verification that reqwest does not offer: certificate pinning, and on
//! Android trusting the platform roots, optionally plus custom roots.

use std::sync::Arc;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::WebPkiServerVerifier;
use rustls::crypto::{CryptoProvider, WebPkiSupportedAlgorithms};
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, ServerName, UnixTime};
use rustls::server::ParsedCertificate;
use rustls::{CertificateError, DigitallySignedStruct, OtherError, RootCertStore, SignatureScheme};

use crate::api::client::{
    CertificatePin, CertificatePinKind, RootCertSource, TlsSettings, TlsVersion,
};
use crate::api::error::OxHttpError;
use crate::api::http::HttpVersionPref;
#[cfg(target_os = "android")]
use crate::utils::android_verifier::AndroidVerifier;
use crate::utils::blocking::BlockingVerifier;

/// Accepts a server certificate if `primary` (the platform verifier) or
/// `extra` (a verifier for the custom roots) accepts it.
#[cfg(any(target_os = "android", test))]
#[derive(Debug)]
pub(crate) struct EitherVerifier {
    /// The verifier tried first.
    primary: Arc<dyn ServerCertVerifier>,
    /// The verifier for the custom roots, also used for handshake signatures.
    extra: Arc<WebPkiServerVerifier>,
}

#[cfg(any(target_os = "android", test))]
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

/// Accepts a server certificate if `chain` accepts it and one of the pins matches.
struct PinnedVerifier {
    /// The verifier of the certificate chain. If `None`, a matching pin is enough: it
    /// identifies the server, so its name and the validity period are not checked either.
    chain: Option<Arc<dyn ServerCertVerifier>>,
    /// The pins, of which one must match.
    pins: Vec<(CertificatePinKind, Vec<u8>)>,
    /// The algorithms accepted for handshake signatures.
    algorithms: WebPkiSupportedAlgorithms,
}

impl std::fmt::Debug for PinnedVerifier {
    /// Writes the pins.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PinnedVerifier")
            .field("chain", &self.chain)
            .field("pins", &self.pins)
            .finish_non_exhaustive()
    }
}

impl ServerCertVerifier for PinnedVerifier {
    /// Verifies the chain, if required, and then the pins.
    // Only `end_entity` is compared with the pins: the server proves to own its key. It
    // chooses `intermediates` freely, so an attacker could add the pinned certificate there.
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        if let Some(chain) = &self.chain {
            chain.verify_server_cert(end_entity, intermediates, server_name, ocsp_response, now)?;
        }

        let public_key = ParsedCertificate::try_from(end_entity)?.subject_public_key_info();
        let public_key = sha256(&public_key);
        let certificate = sha256(end_entity);
        let matches = self.pins.iter().any(|(kind, pin)| match kind {
            CertificatePinKind::PublicKey => *pin == public_key,
            CertificatePinKind::Certificate => *pin == certificate,
        });
        if matches {
            return Ok(ServerCertVerified::assertion());
        }
        let message = format!(
            "The server certificate matches no pin: the SHA-256 hash of its public key is {}, \
             that of the certificate {}",
            hex(&public_key),
            hex(&certificate)
        );
        Err(CertificateError::Other(OtherError(Arc::new(std::io::Error::other(message)))).into())
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls12_signature(message, cert, dss, &self.algorithms)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &self.algorithms)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.algorithms.supported_schemes()
    }
}

/// Returns the SHA-256 hash of `data`.
fn sha256(data: &[u8]) -> Vec<u8> {
    aws_lc_rs::digest::digest(&aws_lc_rs::digest::SHA256, data)
        .as_ref()
        .to_vec()
}

/// Returns `bytes` in hexadecimal.
fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

/// Builds the rustls configuration for `tls_settings` with certificate pins.
///
/// Fails if certificate verification is disabled, which contradicts the pins.
pub(crate) fn pinned_config(
    tls_settings: &TlsSettings,
    version_pref: HttpVersionPref,
) -> Result<rustls::ClientConfig, OxHttpError> {
    if !tls_settings.verify_certificates {
        return Err(OxHttpError::OxHttpUnknownError(
            "Certificate pins cannot be combined with disabled certificate verification. \
             To trust only the pins, use no root certificates instead"
                .to_string(),
        ));
    }
    let provider = crypto_provider();
    let verifier = PinnedVerifier {
        chain: chain_verifier(tls_settings, &provider)?,
        pins: tls_settings
            .certificate_pins
            .iter()
            .map(|CertificatePin { kind, sha256 }| (*kind, sha256.clone()))
            .collect(),
        algorithms: provider.signature_verification_algorithms,
    };
    config_with_verifier(Arc::new(verifier), provider, tls_settings, version_pref)
}

/// Creates the verifier for the roots of `tls_settings`, or `None` if there are no roots.
fn chain_verifier(
    tls_settings: &TlsSettings,
    provider: &Arc<CryptoProvider>,
) -> Result<Option<Arc<dyn ServerCertVerifier>>, OxHttpError> {
    let custom = &tls_settings.trusted_root_certificates;
    Ok(match tls_settings.root_cert_source {
        RootCertSource::None if custom.is_empty() => None,
        RootCertSource::None => Some(webpki_verifier(root_store(custom)?, provider.clone())?),
        RootCertSource::Webpki => {
            let mut roots = root_store(custom)?;
            roots.add_parsable_certificates(
                webpki_root_certs::TLS_SERVER_ROOT_CERTS.iter().cloned(),
            );
            Some(webpki_verifier(roots, provider.clone())?)
        }
        RootCertSource::Platform => Some(platform_verifier(custom, provider)?),
    })
}

/// Creates a verifier trusting the platform roots and the PEM documents `extra_roots`.
#[cfg(not(target_os = "android"))]
fn platform_verifier(
    extra_roots: &[Vec<u8>],
    provider: &Arc<CryptoProvider>,
) -> Result<Arc<dyn ServerCertVerifier>, OxHttpError> {
    // Also valid without extra roots, but only `new` cannot fail because of them.
    let verifier = if extra_roots.is_empty() {
        rustls_platform_verifier::Verifier::new(provider.clone())
    } else {
        rustls_platform_verifier::Verifier::new_with_extra_roots(
            parse_certificates(extra_roots)?,
            provider.clone(),
        )
    };
    let verifier = verifier.map_err(|e| OxHttpError::OxHttpUnknownError(format!("{e:?}")))?;
    Ok(Arc::new(BlockingVerifier(Arc::new(verifier))))
}

/// Creates a verifier trusting the platform roots and the PEM documents `extra_roots`.
#[cfg(target_os = "android")]
fn platform_verifier(
    extra_roots: &[Vec<u8>],
    provider: &Arc<CryptoProvider>,
) -> Result<Arc<dyn ServerCertVerifier>, OxHttpError> {
    let platform = AndroidVerifier::new(provider.signature_verification_algorithms)
        .map_err(OxHttpError::OxHttpUnknownError)?;
    let platform = Arc::new(BlockingVerifier(Arc::new(platform)));
    if extra_roots.is_empty() {
        return Ok(platform);
    }
    Ok(Arc::new(either_verifier(
        platform,
        provider.clone(),
        extra_roots,
    )?))
}

/// Parses the certificates of the PEM documents `pems`. Fails if one of them contains no
/// certificate, which would otherwise go unnoticed until a server is rejected.
pub(crate) fn parse_certificates(
    pems: &[Vec<u8>],
) -> Result<Vec<CertificateDer<'static>>, OxHttpError> {
    let mut certificates = Vec::new();
    for pem in pems {
        let count = certificates.len();
        for certificate in CertificateDer::pem_slice_iter(pem) {
            certificates.push(certificate.map_err(|e| trusted_certificate_error(&e))?);
        }
        if certificates.len() == count {
            return Err(trusted_certificate_error(&"no certificate in PEM format"));
        }
    }
    Ok(certificates)
}

/// Creates a store of the certificates in the PEM documents `pems`.
fn root_store(pems: &[Vec<u8>]) -> Result<RootCertStore, OxHttpError> {
    let mut roots = RootCertStore::empty();
    for certificate in parse_certificates(pems)? {
        roots
            .add(certificate)
            .map_err(|e| trusted_certificate_error(&e))?;
    }
    Ok(roots)
}

/// Creates a verifier trusting only `roots`.
fn webpki_verifier(
    roots: RootCertStore,
    provider: Arc<CryptoProvider>,
) -> Result<Arc<WebPkiServerVerifier>, OxHttpError> {
    WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider)
        .build()
        .map_err(|e| trusted_certificate_error(&e))
}

/// Returns the error for a trusted root certificate that cannot be used.
pub(crate) fn trusted_certificate_error(error: &dyn std::fmt::Debug) -> OxHttpError {
    OxHttpError::OxHttpUnknownError(format!("Error adding trusted certificate: {error:?}"))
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
#[cfg(any(target_os = "android", test))]
fn either_verifier(
    primary: Arc<dyn ServerCertVerifier>,
    provider: Arc<CryptoProvider>,
    extra_roots: &[Vec<u8>],
) -> Result<EitherVerifier, OxHttpError> {
    let extra = webpki_verifier(root_store(extra_roots)?, provider)?;
    Ok(EitherVerifier { primary, extra })
}

/// Builds the rustls configuration for `tls_settings` with the platform roots, see
/// [`BlockingVerifier`] for the difference to the one reqwest would build.
pub(crate) fn platform_config(
    tls_settings: &TlsSettings,
    version_pref: HttpVersionPref,
) -> Result<rustls::ClientConfig, OxHttpError> {
    let provider = crypto_provider();
    let verifier = platform_verifier(&tls_settings.trusted_root_certificates, &provider)?;
    config_with_verifier(verifier, provider, tls_settings, version_pref)
}

/// Builds the rustls configuration reqwest would build from `tls_settings`
/// and `version_pref`, except that server certificates are verified by `verifier`.
///
/// reqwest derives the HTTP/3 configuration from this one, replacing the ALPN.
pub(crate) fn config_with_verifier(
    verifier: Arc<dyn ServerCertVerifier>,
    provider: Arc<CryptoProvider>,
    tls_settings: &TlsSettings,
    version_pref: HttpVersionPref,
) -> Result<rustls::ClientConfig, OxHttpError> {
    let error = |e: &dyn std::fmt::Debug| OxHttpError::OxHttpUnknownError(format!("{e:?}"));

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
        .with_custom_certificate_verifier(verifier);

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
    fn parses_all_certificates_of_each_document() {
        let bundle = [CA, SERVER].concat();
        assert_eq!(parse_certificates(&[bundle, CA.to_vec()]).unwrap().len(), 3);
    }

    #[test]
    fn rejects_a_document_without_a_certificate() {
        for text in ["", "ca.pem", "-----BEGIN CERTIFICATE-----"] {
            assert!(
                parse_certificates(&[CA.to_vec(), text.into()]).is_err(),
                "{text:?}"
            );
        }
    }

    #[test]
    fn builds_a_config_with_the_protocols_of_the_settings() {
        let (provider, primary) = mozilla();
        let settings = TlsSettings {
            root_cert_source: RootCertSource::Platform,
            trusted_root_certificates: vec![CA.to_vec()],
            verify_certificates: true,
            certificate_pins: vec![],
            client_certificate: None,
            min_tls_version: Some(TlsVersion::Tls1_3),
            max_tls_version: None,
            sni: false,
        };
        let config =
            config_with_verifier(primary, provider, &settings, HttpVersionPref::Http11).unwrap();
        assert_eq!(config.alpn_protocols, vec![b"http/1.1".to_vec()]);
        assert!(!config.enable_sni);
    }

    /// Verifies [`SERVER`], sent together with [`CA`], for `name` with a pin of `kind` for
    /// the certificate `pinned`; trusts `root` or, if `None`, the pin alone.
    fn verify_pinned(
        name: &str,
        root: Option<&[u8]>,
        kind: CertificatePinKind,
        pinned: &[u8],
    ) -> Result<ServerCertVerified, rustls::Error> {
        let (provider, _) = mozilla();
        let pinned = CertificateDer::from_pem_slice(pinned).unwrap();
        let hash = match kind {
            CertificatePinKind::PublicKey => sha256(
                &ParsedCertificate::try_from(&pinned)
                    .unwrap()
                    .subject_public_key_info(),
            ),
            CertificatePinKind::Certificate => sha256(&pinned),
        };
        let verifier = PinnedVerifier {
            chain: root.map(|root| {
                let roots = root_store(&[root.to_vec()]).unwrap();
                webpki_verifier(roots, provider.clone()).unwrap() as Arc<dyn ServerCertVerifier>
            }),
            pins: vec![(CertificatePinKind::Certificate, vec![0; 32]), (kind, hash)],
            algorithms: provider.signature_verification_algorithms,
        };
        verifier.verify_server_cert(
            &CertificateDer::from_pem_slice(SERVER).unwrap(),
            &[CertificateDer::from_pem_slice(CA).unwrap()],
            &ServerName::try_from(name.to_owned()).unwrap(),
            &[],
            UnixTime::now(),
        )
    }

    /// Both kinds of pins.
    const KINDS: [CertificatePinKind; 2] = [
        CertificatePinKind::PublicKey,
        CertificatePinKind::Certificate,
    ];

    #[test]
    fn accepts_a_pinned_certificate_with_a_trusted_chain() {
        for kind in KINDS {
            assert!(verify_pinned("localhost", Some(CA), kind, SERVER).is_ok());
        }
    }

    #[test]
    fn rejects_a_pinned_certificate_with_an_untrusted_chain() {
        for kind in KINDS {
            // Trusts only the server certificate itself, which names another issuer.
            assert!(verify_pinned("localhost", Some(SERVER), kind, SERVER).is_err());
            assert!(verify_pinned("example.com", Some(CA), kind, SERVER).is_err());
        }
    }

    #[test]
    fn accepts_a_pinned_certificate_without_roots() {
        for kind in KINDS {
            assert!(verify_pinned("example.com", None, kind, SERVER).is_ok());
        }
    }

    #[test]
    fn does_not_match_pins_with_the_other_certificates_of_the_server() {
        for kind in KINDS {
            for root in [None, Some(CA)] {
                let error = verify_pinned("localhost", root, kind, CA).unwrap_err();
                assert!(format!("{error:?}").contains("matches no pin"), "{error:?}");
            }
        }
    }
}

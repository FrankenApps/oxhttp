//! Generates a throwaway CA and server certificate on every start, and the
//! rustls configurations of the TLS and QUIC listeners.

use std::sync::Arc;

use rcgen::{
    BasicConstraints, CertificateParams, CertifiedIssuer, DnType, ExtendedKeyUsagePurpose, IsCa,
    KeyPair, KeyUsagePurpose, PublicKeyData,
};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use time::{Duration, OffsetDateTime};

/// A server certificate chain, its key and the PEM of the CA that signed it.
pub struct Certificates {
    /// The CA certificate in PEM format, to be trusted by the clients.
    pub ca_pem: String,
    /// Another CA certificate in PEM format that signed nothing, for testing
    /// that trusting the wrong CA fails.
    pub unrelated_ca_pem: String,
    /// The SHA-256 hash of the server's public key in hexadecimal, for certificate pins.
    pub public_key_sha256: String,
    /// The server certificate followed by the CA certificate.
    chain: Vec<CertificateDer<'static>>,
    /// The private key of the server certificate (PKCS#8 DER).
    key: Vec<u8>,
}

/// Creates a CA and a server certificate for the subject alternative names
/// `sans`; entries that parse as IP addresses become IP SANs.
///
/// Both are short-lived (a few days) and ECDSA P-256, which also satisfies
/// the stricter Apple platform verifier.
pub fn generate(sans: &[String]) -> Result<Certificates, rcgen::Error> {
    let now = OffsetDateTime::now_utc();
    let ca = generate_ca("oxhttp e2e test CA", now)?;
    let unrelated_ca = generate_ca("oxhttp e2e unrelated CA", now)?;

    let mut params = CertificateParams::new(sans.to_vec())?;
    params
        .distinguished_name
        .push(DnType::CommonName, "oxhttp e2e server");
    params.is_ca = IsCa::ExplicitNoCa;
    params.key_usages = vec![KeyUsagePurpose::DigitalSignature];
    params.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
    params.use_authority_key_identifier_extension = true;
    params.not_before = now - Duration::days(1);
    params.not_after = now + Duration::days(7);
    let key = KeyPair::generate()?;
    let certificate = params.signed_by(&key, &ca)?;

    Ok(Certificates {
        ca_pem: ca.pem(),
        unrelated_ca_pem: unrelated_ca.pem(),
        public_key_sha256: ring::digest::digest(
            &ring::digest::SHA256,
            &key.subject_public_key_info(),
        )
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect(),
        chain: vec![certificate.der().clone(), ca.der().clone()],
        key: key.serialize_der(),
    })
}

/// Creates a self-signed CA named `name`, valid from a day before `now` for a week.
fn generate_ca(
    name: &str,
    now: OffsetDateTime,
) -> Result<CertifiedIssuer<'static, KeyPair>, rcgen::Error> {
    let mut params = CertificateParams::new(Vec::<String>::new())?;
    params.distinguished_name.push(DnType::CommonName, name);
    params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
    params.key_usages = vec![
        KeyUsagePurpose::KeyCertSign,
        KeyUsagePurpose::CrlSign,
        KeyUsagePurpose::DigitalSignature,
    ];
    params.not_before = now - Duration::days(1);
    params.not_after = now + Duration::days(7);
    CertifiedIssuer::self_signed(params, KeyPair::generate()?)
}

/// Creates a rustls server configuration offering the ALPN protocols `alpn`.
pub fn server_config(
    certificates: &Certificates,
    alpn: &[&[u8]],
) -> Result<rustls::ServerConfig, rustls::Error> {
    // Explicit provider: the process-wide default would be ambiguous if another
    // dependency enabled aws-lc-rs. ring is deprecated only for lacking
    // post-quantum key exchange, which does not matter here.
    #[allow(deprecated)]
    let provider = rustls::crypto::ring::default_provider();
    let mut config = rustls::ServerConfig::builder_with_provider(Arc::new(provider))
        .with_safe_default_protocol_versions()?
        .with_no_client_auth()
        .with_single_cert(
            certificates.chain.clone(),
            PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(certificates.key.clone())),
        )?;
    config.alpn_protocols = alpn.iter().map(|p| p.to_vec()).collect();
    Ok(config)
}

//! Verifies server certificates with the check that Android uses for the connections of the app.
//!
//! Like Android, it does not look up revoked certificates online. `rustls-platform-verifier` always
//! does, and rejects a certificate if that fails.
use std::sync::{Arc, OnceLock};

use jni::errors::Error;
use jni::objects::{JObject, JObjectArray, JValue};
use jni::refs::Global;
use jni::{jni_sig, jni_str, Env, JavaVM};
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::client::verify_server_name;
use rustls::crypto::WebPkiSupportedAlgorithms;
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::ParsedCertificate;
use rustls::{CertificateError, DigitallySignedStruct, OtherError, SignatureScheme};

/// The `X509TrustManagerExtensions` of the app, which also applies later changes of the settings
/// of Android.
static TRUST_MANAGER: OnceLock<Global<JObject<'static>>> = OnceLock::new();

/// The extended key usage of server certificates.
const SERVER_AUTH: &str = "1.3.6.1.5.5.7.3.1";

/// Accepts the server certificates that Android trusts according to the network security config
/// of the app.
#[derive(Debug)]
pub(crate) struct AndroidVerifier {
    /// The algorithms accepted for handshake signatures.
    algorithms: WebPkiSupportedAlgorithms,
}

impl AndroidVerifier {
    /// Fails if the app does not use `oxhttp_flutter`, whose plugin provides the Java VM.
    pub(crate) fn new(algorithms: WebPkiSupportedAlgorithms) -> Result<Self, String> {
        if JavaVM::singleton().is_err() {
            return Err(
                "RootCertSource.platform requires the oxhttp_flutter package on Android"
                    .to_string(),
            );
        }
        Ok(Self { algorithms })
    }
}

impl ServerCertVerifier for AndroidVerifier {
    /// Blocks its thread, see `utils::blocking`. Uses the clock of Android instead of `now`.
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let certificate = ParsedCertificate::try_from(end_entity)?;
        let chain: Vec<&[u8]> = std::iter::once(end_entity)
            .chain(intermediates)
            .map(|certificate| certificate.as_ref())
            .collect();
        let host = server_name.to_str();
        // The network security config knows host names only without the dot of the root.
        let host = host.strip_suffix('.').unwrap_or(&host);

        JavaVM::singleton()
            .and_then(|vm| vm.attach_current_thread(|env| check_chain(env, &chain, host)))
            .map_err(|e| {
                rustls::Error::General(format!("Android failed to check the certificate: {e:?}"))
            })??;
        // Android uses the host name only to select the network security config.
        verify_server_name(&certificate, server_name)?;
        Ok(ServerCertVerified::assertion())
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

/// Checks that Android trusts the DER certificates `chain` of the server `host`, whose own
/// certificate is the first one. The outer error means that the check itself failed.
fn check_chain(
    env: &mut Env,
    chain: &[&[u8]],
    host: &str,
) -> Result<Result<(), CertificateError>, Error> {
    let certificates = match parse_chain(env, chain)? {
        Ok(certificates) => certificates,
        Err(_) => return Ok(Err(CertificateError::BadEncoding)),
    };

    // Android skips these two checks if it trusts the certificate of the server itself.
    let certificate = certificates.get_element(env, 0)?;
    if let Err(rejection) = check_validity(env, &certificate)? {
        return Ok(Err(rejection));
    }
    if !is_for_servers(env, &certificate)? {
        return Ok(Err(CertificateError::InvalidPurpose));
    }

    let trust_manager = trust_manager(env)?;
    // Android ignores the key exchange, but does not accept an empty string.
    let key_exchange = env.new_string("RSA")?;
    let host = env.new_string(host)?;
    let result = catch_certificate_exception(env, |env| {
        env.call_method(
            trust_manager,
            jni_str!("checkServerTrusted"),
            jni_sig!(
                "([Ljava/security/cert/X509Certificate;Ljava/lang/String;Ljava/lang/String;)Ljava/util/List;"
            ),
            &[
                JValue::Object(&certificates),
                JValue::Object(&key_exchange),
                JValue::Object(&host),
            ],
        )?
        .l()
    })?;
    Ok(match result {
        Ok(_) => Ok(()),
        Err(rejection) => {
            let message = format!(
                "Android does not trust the certificate: {}",
                rejection.message
            );
            Err(CertificateError::Other(OtherError(Arc::new(
                std::io::Error::other(message),
            ))))
        }
    })
}

/// Converts the DER certificates `chain` into an array of `X509Certificate`.
fn parse_chain<'local>(
    env: &mut Env<'local>,
    chain: &[&[u8]],
) -> Result<Result<JObjectArray<'local>, Rejection>, Error> {
    let kind = env.new_string("X.509")?;
    let factory = env
        .call_static_method(
            jni_str!("java/security/cert/CertificateFactory"),
            jni_str!("getInstance"),
            jni_sig!("(Ljava/lang/String;)Ljava/security/cert/CertificateFactory;"),
            &[JValue::Object(&kind)],
        )?
        .l()?;
    let certificates = env.new_object_array(
        chain.len() as i32,
        jni_str!("java/security/cert/X509Certificate"),
        JObject::null(),
    )?;
    for (index, der) in chain.iter().enumerate() {
        // The server chooses the number of certificates, but older versions of Android abort the
        // app if there are more than 512 local references.
        let result = env.with_local_frame(8, |env| {
            let bytes = env.byte_array_from_slice(der)?;
            let stream = env.new_object(
                jni_str!("java/io/ByteArrayInputStream"),
                jni_sig!("([B)V"),
                &[JValue::Object(&bytes)],
            )?;
            let certificate = catch_certificate_exception(env, |env| {
                env.call_method(
                    &factory,
                    jni_str!("generateCertificate"),
                    jni_sig!("(Ljava/io/InputStream;)Ljava/security/cert/Certificate;"),
                    &[JValue::Object(&stream)],
                )?
                .l()
            })?;
            match certificate {
                Ok(certificate) => certificates
                    .set_element(env, index, &certificate)
                    .map(Ok::<(), Rejection>),
                Err(rejection) => Ok(Err(rejection)),
            }
        })?;
        if let Err(rejection) = result {
            return Ok(Err(rejection));
        }
    }
    Ok(Ok(certificates))
}

/// Checks the validity period of `certificate`.
fn check_validity(
    env: &mut Env,
    certificate: &JObject,
) -> Result<Result<(), CertificateError>, Error> {
    let result = catch_certificate_exception(env, |env| {
        env.call_method(certificate, jni_str!("checkValidity"), jni_sig!("()V"), &[])
    })?;
    Ok(match result {
        Ok(_) => Ok(()),
        Err(rejection) if rejection.class.ends_with("NotYetValidException") => {
            Err(CertificateError::NotValidYet)
        }
        Err(_) => Err(CertificateError::Expired),
    })
}

/// Returns whether servers may use `certificate`, which is the case without extended key usages.
fn is_for_servers(env: &mut Env, certificate: &JObject) -> Result<bool, Error> {
    let usages = catch_certificate_exception(env, |env| {
        env.call_method(
            certificate,
            jni_str!("getExtendedKeyUsage"),
            jni_sig!("()Ljava/util/List;"),
            &[],
        )?
        .l()
    })?;
    let Ok(usages) = usages else {
        return Ok(false);
    };
    if usages.is_null() {
        return Ok(true);
    }
    let server_auth = env.new_string(SERVER_AUTH)?;
    env.call_method(
        &usages,
        jni_str!("contains"),
        jni_sig!("(Ljava/lang/Object;)Z"),
        &[JValue::Object(&server_auth)],
    )?
    .z()
}

/// Returns [`TRUST_MANAGER`], creating it for the first certificate.
fn trust_manager(env: &mut Env) -> Result<&'static Global<JObject<'static>>, Error> {
    if let Some(trust_manager) = TRUST_MANAGER.get() {
        return Ok(trust_manager);
    }
    let factory = jni_str!("javax/net/ssl/TrustManagerFactory");
    let algorithm = env
        .call_static_method(
            factory,
            jni_str!("getDefaultAlgorithm"),
            jni_sig!("()Ljava/lang/String;"),
            &[],
        )?
        .l()?;
    let factory = env
        .call_static_method(
            factory,
            jni_str!("getInstance"),
            jni_sig!("(Ljava/lang/String;)Ljavax/net/ssl/TrustManagerFactory;"),
            &[JValue::Object(&algorithm)],
        )?
        .l()?;
    // With a key store instead of null, Android would ignore the network security config.
    env.call_method(
        &factory,
        jni_str!("init"),
        jni_sig!("(Ljava/security/KeyStore;)V"),
        &[JValue::Object(&JObject::null())],
    )?;
    let managers = env
        .call_method(
            &factory,
            jni_str!("getTrustManagers"),
            jni_sig!("()[Ljavax/net/ssl/TrustManager;"),
            &[],
        )?
        .l()?;
    // Android always returns a single `X509TrustManager`; anything else fails here.
    let manager = env
        .cast_local::<JObjectArray>(managers)?
        .get_element(env, 0)?;
    if !env.is_instance_of(&manager, jni_str!("javax/net/ssl/X509TrustManager"))? {
        return Err(Error::WrongObjectType);
    }
    let extensions = env.new_object(
        jni_str!("android/net/http/X509TrustManagerExtensions"),
        jni_sig!("(Ljavax/net/ssl/X509TrustManager;)V"),
        &[JValue::Object(&manager)],
    )?;
    let extensions = env.new_global_ref(extensions)?;
    Ok(TRUST_MANAGER.get_or_init(|| extensions))
}

/// A caught `CertificateException`.
struct Rejection {
    /// The name of its class.
    class: String,
    /// Its message.
    message: String,
}

/// Runs `call` and returns the `CertificateException` it throws as the inner error. Every other
/// exception is an outer error.
fn catch_certificate_exception<'local, T>(
    env: &mut Env<'local>,
    call: impl FnOnce(&mut Env<'local>) -> Result<T, Error>,
) -> Result<Result<T, Rejection>, Error> {
    let error = match call(env) {
        Ok(value) => return Ok(Ok(value)),
        Err(Error::JavaException) => match env.exception_catch() {
            Ok(()) => Error::JavaException,
            Err(error) => error,
        },
        Err(error) => error,
    };
    if let Error::CaughtJavaException {
        exception,
        name,
        msg,
        ..
    } = &error
    {
        let class = jni_str!("java/security/cert/CertificateException");
        // The exception is null if it could not be read, and null is an instance of every class.
        if !exception.is_null() && env.is_instance_of(exception, class)? {
            return Ok(Err(Rejection {
                class: name.clone(),
                message: msg.clone(),
            }));
        }
    }
    Err(error)
}

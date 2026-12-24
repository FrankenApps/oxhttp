//! Client configuration and construction of the underlying `reqwest::Client`.
use crate::api::cookie::StoredCookie;
use crate::api::error::OxHttpError;
use crate::api::http::{HttpHeaders, HttpVersionPref};
use crate::utils::blocking::ConnectInTask;
use crate::utils::cookie_jar::CookieJar;
use crate::utils::logger;
use crate::utils::socket_addr::parse_socket_addr;
use crate::utils::system_proxy::system_proxy;
use crate::utils::tls;
use chrono::Duration;
use flutter_rust_bridge::for_generated::anyhow;
use flutter_rust_bridge::{frb, DartFnFuture};
use reqwest::dns::{Addrs, Name, Resolve, Resolving};
use reqwest::header::{HeaderMap, USER_AGENT};
use reqwest::redirect::Policy;
use reqwest::{Certificate, Method, StatusCode, Url};
use std::cell::RefCell;
use std::collections::HashMap;
use std::future::Future;
use std::net::SocketAddr;
use std::sync::Arc;
use tokio::sync::OnceCell;
pub use tokio_util::sync::CancellationToken;

/// The settings a client is created with. `None` keeps the reqwest default.
pub struct ClientSettings {
    /// Cookie handling, cookies are not stored if `None`.
    pub cookie_settings: Option<CookieSettings>,
    /// The HTTP version(s) the client may use.
    pub http_version_pref: HttpVersionPref,
    /// Request, connect and keep-alive timeouts.
    pub timeout_settings: Option<TimeoutSettings>,
    /// Whether a 4xx or 5xx status code is returned as `OxHttpStatusCodeError`.
    pub throw_on_status_code: bool,
    /// The proxies to use; `None` uses those of the environment variables.
    pub proxy_settings: Option<ProxySettings>,
    /// How redirects are followed.
    pub redirect_settings: Option<RedirectSettings>,
    /// Root certificates, client certificate and TLS versions.
    pub tls_settings: Option<TlsSettings>,
    /// Custom DNS resolution.
    pub dns_settings: Option<DnsSettings>,
    /// The connections kept for later requests.
    pub pool_settings: Option<PoolSettings>,
    /// The `User-Agent` header sent with every request.
    pub user_agent: Option<String>,
    /// Headers sent with every request that does not have its own value for them.
    pub default_headers: Option<HttpHeaders>,
    /// Whether compressed bodies are requested and decompressed.
    pub decompress: bool,
    /// The logger (see `register_logger`) that receives the records of this client.
    pub logger_id: Option<u32>,
}

/// Cookie handling of a client.
pub struct CookieSettings {
    /// Whether received cookies are stored and sent with later requests.
    pub store_cookies: bool,
    /// Cookies to start with, e.g. cookies persisted from a previous client.
    pub cookies: Vec<StoredCookie>,
}

/// The proxy configuration of a client.
pub enum ProxySettings {
    /// Disables all proxies, including those of the environment variables.
    NoProxy,
    /// Uses the given proxies instead of those of the environment variables.
    CustomProxyList(Vec<CustomProxy>),
    /// Uses the proxies configured in the settings of the operating system. On Windows and
    /// Linux, those of the environment variables.
    System,
}

/// A proxy used for the requests matching `condition`.
pub struct CustomProxy {
    /// The proxy URL, e.g. `http://localhost:8080` or `socks5://localhost:1080`.
    pub url: String,
    /// The requests this proxy is used for.
    pub condition: ProxyCondition,
    /// Hosts that bypass this proxy, in the format of `NO_PROXY` entries.
    pub no_proxy: Vec<String>,
}

/// Selects the requests a proxy is used for by their URL scheme.
pub enum ProxyCondition {
    /// Only `http` requests.
    Http,
    /// Only `https` requests.
    Https,
    /// All requests.
    All,
}

/// The redirect policy of a client or a single request.
#[derive(Clone, Copy)]
pub enum RedirectSettings {
    /// Redirects are not followed, the redirect response is returned.
    NoRedirect,
    /// Follows at most the given number of redirects.
    LimitedRedirects(u32),
    /// Follows every redirect.
    UnlimitedRedirects,
}

/// A redirect that was followed.
#[derive(Clone, Debug)]
pub struct Redirect {
    /// The status code of the redirect response.
    pub status_code: u16,
    /// The method of the request to `location`.
    pub method: String,
    /// The absolute URL that the redirect leads to.
    pub location: String,
}

/// How a running request follows redirects.
struct RequestRedirects {
    /// Replaces the settings of the client.
    settings: Option<RedirectSettings>,
    /// The method of the request, before any redirect.
    method: Method,
    /// The redirects followed so far.
    followed: RefCell<Vec<Redirect>>,
}

tokio::task_local! {
    /// The redirects of the running request, see `with_redirect_settings`.
    static REQUEST_REDIRECTS: RequestRedirects;
}

impl RequestRedirects {
    /// Records that a response with `status` redirects to `location`.
    fn follow(&self, status: StatusCode, location: &Url) {
        let mut followed = self.followed.borrow_mut();
        let previous = followed.last().map(|redirect| redirect.method.as_str());
        let previous = previous.unwrap_or(self.method.as_str());
        let method = redirected_method(status, previous).to_string();
        followed.push(Redirect {
            status_code: status.as_u16(),
            method,
            location: location.to_string(),
        });
    }
}

/// Returns the method with which reqwest repeats a request with `method` that was answered
/// with `status`.
fn redirected_method(status: StatusCode, method: &str) -> &str {
    match (status, method) {
        (StatusCode::MOVED_PERMANENTLY | StatusCode::FOUND, "POST") => "GET",
        (StatusCode::SEE_OTHER, "HEAD") => "HEAD",
        (StatusCode::SEE_OTHER, _) => "GET",
        _ => method,
    }
}

/// Returns the policy of a client with `settings`, which `with_redirect_settings` can
/// override for a request.
// reqwest has no redirect policy per request, but calls the policy within its future.
fn redirect_policy(settings: Option<RedirectSettings>) -> Policy {
    let client_settings = settings.unwrap_or(RedirectSettings::LimitedRedirects(10));
    Policy::custom(move |attempt| {
        let settings = REQUEST_REDIRECTS.try_with(|request| request.settings);
        let max_redirects = match settings.ok().flatten().unwrap_or(client_settings) {
            RedirectSettings::NoRedirect => return attempt.stop(),
            RedirectSettings::LimitedRedirects(max_redirects) => max_redirects as usize,
            RedirectSettings::UnlimitedRedirects => usize::MAX,
        };
        // The first of the previous URLs is the one of the request.
        if attempt.previous().len() > max_redirects {
            return attempt.error("too many redirects");
        }
        let _ =
            REQUEST_REDIRECTS.try_with(|request| request.follow(attempt.status(), attempt.url()));
        attempt.follow()
    })
}

/// Runs `request` with `method`, following redirects by `settings` or, if `None`, by those
/// of its client. Also returns the redirects that were followed.
pub(crate) async fn with_redirect_settings<T>(
    settings: Option<RedirectSettings>,
    method: Method,
    request: impl Future<Output = T>,
) -> (T, Vec<Redirect>) {
    let redirects = RequestRedirects {
        settings,
        method,
        followed: RefCell::default(),
    };
    let request = async {
        let result = request.await;
        (result, REQUEST_REDIRECTS.with(|r| r.followed.take()))
    };
    REQUEST_REDIRECTS.scope(redirects, request).await
}

/// The idle connections of a client that are kept for later requests.
pub struct PoolSettings {
    /// How long an idle connection is kept; `None` means without a limit.
    pub idle_timeout: Option<Duration>,
    /// The number of idle connections kept per host; `None` means without a limit.
    pub max_idle_per_host: Option<u32>,
}

/// Timeouts of a client. `None` means no timeout.
pub struct TimeoutSettings {
    /// The total time of a request, from connecting until the body is read.
    pub timeout: Option<Duration>,
    /// The time to establish a connection; ignored with HTTP/3.
    pub connect_timeout: Option<Duration>,
    /// The time without a sign of the server, see `OxHttpRequest::read_timeout`.
    pub read_timeout: Option<Duration>,
    /// The TCP and HTTP/2 keep-alive timeout; ignored if zero.
    pub keep_alive_timeout: Option<Duration>,
    /// The interval of HTTP/2 keep-alive pings.
    pub keep_alive_ping: Option<Duration>,
}

/// Converts a timeout; fails if it is negative.
pub(crate) fn std_duration(duration: Duration) -> Result<std::time::Duration, OxHttpError> {
    duration
        .to_std()
        .map_err(|e| OxHttpError::OxHttpUnknownError(e.to_string()))
}

/// The TLS configuration of a client.
pub struct TlsSettings {
    /// The root certificates trusted in addition to `trusted_root_certificates`.
    pub root_cert_source: RootCertSource,
    /// Additional trusted root certificates in PEM format.
    pub trusted_root_certificates: Vec<Vec<u8>>,
    /// Whether server certificates are verified; `false` is insecure.
    pub verify_certificates: bool,
    /// If not empty, the server certificate must also match one of these pins. With
    /// `RootCertSource::None` and no trusted roots, a pin replaces the other checks.
    pub certificate_pins: Vec<CertificatePin>,
    /// The certificate used for client authentication (mTLS).
    pub client_certificate: Option<ClientCertificate>,
    /// The lowest accepted TLS version.
    pub min_tls_version: Option<TlsVersion>,
    /// The highest accepted TLS version.
    pub max_tls_version: Option<TlsVersion>,
    /// Whether Server Name Indication is sent.
    pub sni: bool,
}

/// Identifies an accepted server certificate by a SHA-256 hash.
pub struct CertificatePin {
    /// What is hashed.
    pub kind: CertificatePinKind,
    /// The SHA-256 hash.
    pub sha256: Vec<u8>,
}

/// The part of a certificate that a pin hashes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CertificatePinKind {
    /// The public key (`SubjectPublicKeyInfo`), which can outlive the certificate.
    PublicKey,
    /// The whole certificate, its fingerprint.
    Certificate,
}

/// The source of the trusted root certificates.
pub enum RootCertSource {
    /// The platform's certificate verifier and trust store.
    Platform,
    /// The Mozilla root certificates bundled with the crate.
    Webpki,
    /// Only the custom `trusted_root_certificates`.
    None,
}

/// Custom DNS resolution of a client.
pub enum DnsSettings {
    /// Fixed IP addresses per host name.
    StaticDns(StaticDnsSettings),
    /// Resolution by a Dart callback.
    DynamicDns(DynamicDnsSettings),
}

/// Fixed DNS entries.
pub struct StaticDnsSettings {
    /// IP addresses (optionally with port) per host name.
    pub overrides: HashMap<String, Vec<String>>,
    /// The IP address used for all hosts without an override.
    pub fallback: Option<String>,
}

/// A Dart callback returning the IP addresses of a host name, or the error it threw.
// Without a `Result`, frb panics if the callback throws, which aborts the whole app.
type DartResolver =
    dyn Fn(String) -> DartFnFuture<anyhow::Result<Vec<String>>> + 'static + Send + Sync;

/// DNS resolution by a Dart callback.
pub struct DynamicDnsSettings {
    /// A function that takes a hostname and returns a future that resolves to its IP addresses.
    resolver: Arc<DartResolver>,
}

/// A client certificate and its private key, both in PEM format.
pub struct ClientCertificate {
    /// The certificate (chain) in PEM format.
    pub certificate: Vec<u8>,
    /// The private key in PEM format.
    pub private_key: Vec<u8>,
}

/// A TLS protocol version.
pub enum TlsVersion {
    /// TLS 1.2.
    Tls1_2,
    /// TLS 1.3.
    Tls1_3,
}

impl Default for ClientSettings {
    /// Returns the settings of a client created without explicit settings.
    fn default() -> Self {
        ClientSettings {
            cookie_settings: None,
            http_version_pref: HttpVersionPref::All,
            timeout_settings: None,
            throw_on_status_code: true,
            proxy_settings: None,
            redirect_settings: None,
            tls_settings: None,
            dns_settings: None,
            pool_settings: None,
            user_agent: None,
            default_headers: None,
            decompress: true,
            logger_id: None,
        }
    }
}

/// A configured HTTP client, kept on the Rust side and referenced from Dart.
#[derive(Clone)]
pub struct RequestClient {
    /// The reqwest client holding the connection pool.
    pub(crate) client: reqwest::Client,
    /// The HTTP version set on every request.
    pub(crate) http_version_pref: HttpVersionPref,
    /// Whether a 4xx or 5xx status code is returned as an error.
    pub(crate) throw_on_status_code: bool,
    /// The headers of requests without their own value for them.
    // Not those of reqwest, which keeps only one value per name.
    pub(crate) default_headers: HeaderMap,
    /// The read timeout of requests without their own.
    pub(crate) read_timeout: Option<std::time::Duration>,
    /// Whether the platform verifies certificates, which can block, see `utils::blocking`.
    pub(crate) uses_platform_verifier: bool,

    /// A token that can be used to cancel all requests made by this client.
    pub(crate) cancel_token: CancellationToken,

    /// The cookie jar, if cookies are stored. Shared with the `reqwest` client.
    pub(crate) cookie_jar: Option<Arc<CookieJar>>,

    /// The logger that receives the records of this client's requests.
    pub(crate) logger_id: Option<u32>,
}

/// The client of all requests without a client and settings, created by the first of them.
static DEFAULT_CLIENT: OnceCell<RequestClient> = OnceCell::const_new();

impl RequestClient {
    /// Returns the client with the default settings, which all isolates share.
    pub(crate) async fn shared_default() -> Result<Self, OxHttpError> {
        DEFAULT_CLIENT
            .get_or_try_init(|| async { RequestClient::new(ClientSettings::default()) })
            .await
            .cloned()
    }

    /// Creates a client from `settings`.
    pub(crate) fn new(settings: ClientSettings) -> Result<RequestClient, OxHttpError> {
        logger::sync_scope(settings.logger_id, || {
            let version = settings.http_version_pref;
            let client = create_client(settings, None);
            match &client {
                Ok(_) => log::debug!("Created a client for {version:?}"),
                Err(e) => log::warn!("Failed to create a client: {e:?}"),
            }
            client
        })
    }

    /// Creates the client of one WebSocket handshake from `settings`. It shares the cookies
    /// and the cancel token of `parent`, if given.
    pub(crate) fn for_web_socket(
        mut settings: ClientSettings,
        parent: Option<&RequestClient>,
    ) -> Result<RequestClient, OxHttpError> {
        // ALPN must agree with the HTTP/1.1 upgrade, even when HTTP/2 or HTTP/3 was requested.
        settings.http_version_pref = HttpVersionPref::Http11;
        // Redirecting an upgrade can forward credentials or downgrade wss to ws.
        settings.redirect_settings = Some(RedirectSettings::NoRedirect);
        logger::sync_scope(settings.logger_id, || {
            let mut client = create_client(
                settings,
                parent.and_then(|parent| parent.cookie_jar.clone()),
            )?;
            if let Some(parent) = parent {
                client.cancel_token = parent.cancel_token.clone();
            }
            Ok(client)
        })
    }
}

/// The number of bytes a server may send on an HTTP/3 stream ahead of what was read.
// It limits the speed of a download to the window per round trip. The default of quinn,
// 1.25 MB, allows 100 Mbit/s with 100 ms.
#[cfg(feature = "http3")]
const HTTP3_STREAM_WINDOW: u64 = 8 * 1024 * 1024;

/// Builds the reqwest client from `settings`, and its cookie jar unless there is a
/// `shared_jar`.
fn create_client(
    settings: ClientSettings,
    shared_jar: Option<Arc<CookieJar>>,
) -> Result<RequestClient, OxHttpError> {
    let mut cookie_jar = shared_jar;
    let mut read_timeout = None;
    let mut default_headers = HeaderMap::new();
    let uses_platform_verifier = settings.tls_settings.as_ref().is_some_and(|tls_settings| {
        tls_settings.verify_certificates
            && matches!(tls_settings.root_cert_source, RootCertSource::Platform)
    });
    let uses_system_proxy = matches!(settings.proxy_settings, Some(ProxySettings::System));
    let client: reqwest::Client = {
        // For the certificate of the server in the responses.
        let mut client = reqwest::Client::builder()
            .tls_info(true)
            // Clients have to accept them (RFC 9112, section 5.2).
            .http1_allow_obsolete_multiline_headers_in_responses(true);
        if let Some(proxy_settings) = settings.proxy_settings {
            match proxy_settings {
                ProxySettings::NoProxy => client = client.no_proxy(),
                ProxySettings::CustomProxyList(proxies) => {
                    for proxy in proxies {
                        client = client.proxy(create_proxy(proxy)?);
                    }
                }
                ProxySettings::System => {
                    if let Some(proxy) = system_proxy().map_err(OxHttpError::OxHttpUnknownError)? {
                        client = client.proxy(proxy);
                    }
                }
            }
        }

        if let (None, Some(cookie_settings)) = (&cookie_jar, settings.cookie_settings) {
            if cookie_settings.store_cookies {
                // Our own jar instead of reqwest's `Jar`, which cannot be read.
                cookie_jar = Some(Arc::new(
                    CookieJar::new(cookie_settings.cookies)
                        .map_err(OxHttpError::OxHttpUnknownError)?,
                ));
            }
        }
        if let Some(jar) = &cookie_jar {
            client = client.cookie_provider(jar.clone());
        }

        client = client.redirect(redirect_policy(settings.redirect_settings));

        if let Some(timeout_settings) = settings.timeout_settings {
            if let Some(timeout) = timeout_settings.timeout {
                client = client.timeout(std_duration(timeout)?);
            }
            if let Some(timeout) = timeout_settings.connect_timeout {
                client = client.connect_timeout(std_duration(timeout)?);
            }
            // Not the read timeout of reqwest: it also limits the time to send the request
            // body, and a request cannot replace it.
            read_timeout = timeout_settings
                .read_timeout
                .map(std_duration)
                .transpose()?;

            if let Some(keep_alive_timeout) = timeout_settings.keep_alive_timeout {
                let timeout = std_duration(keep_alive_timeout)?;
                if timeout.as_millis() > 0 {
                    client = client.tcp_keepalive(timeout);
                    client = client.http2_keep_alive_while_idle(true);
                    client = client.http2_keep_alive_timeout(timeout);
                }
            }

            if let Some(keep_alive_ping) = timeout_settings.keep_alive_ping {
                client = client.http2_keep_alive_interval(std_duration(keep_alive_ping)?);
            }
        }

        let version_pref = settings.http_version_pref;
        let tls_config = match &settings.tls_settings {
            Some(tls_settings) if !tls_settings.certificate_pins.is_empty() => {
                Some(tls::pinned_config(tls_settings, version_pref)?)
            }
            Some(tls_settings) if uses_platform_verifier => {
                Some(tls::platform_config(tls_settings, version_pref)?)
            }
            _ => None,
        };
        if uses_platform_verifier || uses_system_proxy {
            client = client.connector_layer(ConnectInTask {
                logger_id: settings.logger_id,
            });
        }

        if let Some(config) = tls_config {
            // reqwest ignores its own TLS options then, so `config` covers all settings.
            client = client.tls_backend_preconfigured(config);
        } else if let Some(tls_settings) = settings.tls_settings {
            // Caller-supplied custom roots (PEM), always layered on top.
            let custom_certs = tls_settings
                .trusted_root_certificates
                .iter()
                .map(|cert| {
                    Certificate::from_pem(cert).map_err(|e| {
                        OxHttpError::OxHttpUnknownError(format!(
                            "Error adding trusted certificate: {e:?}"
                        ))
                    })
                })
                .collect::<Result<Vec<Certificate>, OxHttpError>>()?;

            match tls_settings.root_cert_source {
                // Only without verification, see `platform_config`.
                RootCertSource::Platform => {}
                RootCertSource::Webpki => {
                    let mut certs = custom_certs;
                    certs.extend(webpki_root_certs()?);
                    client = client.tls_certs_only(certs);
                }
                RootCertSource::None => {
                    client = client.tls_certs_only(custom_certs);
                }
            }

            if !tls_settings.verify_certificates {
                client = client.danger_accept_invalid_certs(true);
            }

            if let Some(client_certificate) = tls_settings.client_certificate {
                let identity = &[
                    client_certificate.certificate.as_slice(),
                    "\n".as_bytes(),
                    client_certificate.private_key.as_slice(),
                ]
                .concat();

                client = client.identity(
                    reqwest::Identity::from_pem(identity)
                        .map_err(|e| OxHttpError::OxHttpUnknownError(format!("{e:?}")))?,
                );
            }

            if let Some(min_tls_version) = tls_settings.min_tls_version {
                client = client.min_tls_version(match min_tls_version {
                    TlsVersion::Tls1_2 => reqwest::tls::Version::TLS_1_2,
                    TlsVersion::Tls1_3 => reqwest::tls::Version::TLS_1_3,
                });
            }

            if let Some(max_tls_version) = tls_settings.max_tls_version {
                client = client.max_tls_version(match max_tls_version {
                    TlsVersion::Tls1_2 => reqwest::tls::Version::TLS_1_2,
                    TlsVersion::Tls1_3 => reqwest::tls::Version::TLS_1_3,
                });
            }

            client = client.tls_sni(tls_settings.sni);
        } else {
            // No TLS settings supplied: respect the default root cert source (Webpki).
            client = client.tls_certs_only(webpki_root_certs()?);
        }

        client = match settings.http_version_pref {
            HttpVersionPref::Http10 | HttpVersionPref::Http11 => client.http1_only(),
            HttpVersionPref::Http2 => client.http2_prior_knowledge(),
            #[cfg(feature = "http3")]
            HttpVersionPref::Http3 => client
                .http3_prior_knowledge()
                // It would abort the running responses of a connection opened longer ago,
                // once there is another request. QUIC closes idle connections itself.
                .pool_idle_timeout(None)
                .http3_stream_receive_window(HTTP3_STREAM_WINDOW),
            #[cfg(not(feature = "http3"))]
            HttpVersionPref::Http3 => {
                return Err(OxHttpError::OxHttpUnknownError(
                    "HTTP/3 is not available: the native library was built with \
                     hooks.user_defines.oxhttp.http3 set to false"
                        .to_string(),
                ))
            }
            HttpVersionPref::All => client,
        };

        if let Some(dns_settings) = settings.dns_settings {
            match dns_settings {
                DnsSettings::StaticDns(settings) => {
                    if let Some(fallback) = settings.fallback {
                        client = client.dns_resolver(Arc::new(StaticResolver {
                            address: parse_socket_addr(&fallback)?,
                        }));
                    }

                    for (hostname, addresses) in settings.overrides {
                        let addresses = addresses
                            .iter()
                            .map(|address| parse_socket_addr(address))
                            .collect::<Result<Vec<_>, _>>()?;
                        client = client.resolve_to_addrs(&hostname, &addresses);
                    }
                }
                DnsSettings::DynamicDns(settings) => {
                    client = client.dns_resolver(Arc::new(DynamicResolver {
                        resolver: settings.resolver,
                    }));
                }
            }
        }

        let is_http3 = matches!(settings.http_version_pref, HttpVersionPref::Http3);
        if let (false, Some(pool_settings)) = (is_http3, settings.pool_settings) {
            let idle_timeout = pool_settings.idle_timeout.map(std_duration).transpose()?;
            client = client.pool_idle_timeout(idle_timeout);
            if idle_timeout.is_some_and(|timeout| timeout.is_zero()) {
                // hyper would not reuse the connections, but keep them open.
                client = client.pool_max_idle_per_host(0);
            } else if let Some(max_idle) = pool_settings.max_idle_per_host {
                client = client.pool_max_idle_per_host(max_idle as usize);
            }
        }

        if !settings.decompress {
            client = client.no_gzip().no_brotli().no_zstd().no_deflate();
        }

        if let Some(headers) = settings.default_headers {
            default_headers = headers.to_header_map()?;
        }
        if let Some(user_agent) = settings.user_agent {
            default_headers.remove(USER_AGENT);
            client = client.user_agent(user_agent);
        }

        client
            .build()
            .map_err(|e| OxHttpError::OxHttpUnknownError(format!("{e:?}")))?
    };

    Ok(RequestClient {
        client,
        http_version_pref: settings.http_version_pref,
        throw_on_status_code: settings.throw_on_status_code,
        default_headers,
        read_timeout,
        uses_platform_verifier,
        cancel_token: CancellationToken::new(),
        cookie_jar,
        logger_id: settings.logger_id,
    })
}

/// Converts `proxy` into a reqwest proxy.
fn create_proxy(proxy: CustomProxy) -> Result<reqwest::Proxy, OxHttpError> {
    let reqwest_proxy = match proxy.condition {
        ProxyCondition::Http => reqwest::Proxy::http(&proxy.url),
        ProxyCondition::Https => reqwest::Proxy::https(&proxy.url),
        ProxyCondition::All => reqwest::Proxy::all(&proxy.url),
    }
    .map_err(|e| OxHttpError::OxHttpUnknownError(format!("Error creating proxy: {e:?}")))?;

    // `from_string` returns `None` for an empty list, which keeps the default.
    Ok(reqwest_proxy.no_proxy(reqwest::NoProxy::from_string(&proxy.no_proxy.join(","))))
}

/// The webpki (Mozilla) root certificates bundled with the crate.
fn webpki_root_certs() -> Result<Vec<Certificate>, OxHttpError> {
    webpki_root_certs::TLS_SERVER_ROOT_CERTS
        .iter()
        .map(|der| {
            Certificate::from_der(der.as_ref()).map_err(|e| {
                OxHttpError::OxHttpUnknownError(format!("Error adding webpki root: {e:?}"))
            })
        })
        .collect()
}

/// Resolves every host name to the same address.
struct StaticResolver {
    /// The address returned for every host name.
    address: SocketAddr,
}

impl Resolve for StaticResolver {
    /// Returns the fixed address, whatever the host name.
    fn resolve(&self, _: Name) -> Resolving {
        let addrs: Addrs = Box::new(vec![self.address].clone().into_iter());
        Box::pin(futures_util::future::ready(Ok(addrs)))
    }
}

/// Resolves host names by calling back into Dart.
struct DynamicResolver {
    /// The Dart callback returning the IP addresses of a host name.
    resolver: Arc<DartResolver>,
}

impl Resolve for DynamicResolver {
    /// Asks the Dart callback for the addresses of `name`, skipping invalid ones; fails if
    /// the callback throws.
    fn resolve(&self, name: Name) -> Resolving {
        let resolver = self.resolver.clone();
        Box::pin(async move {
            let addresses = resolver(name.as_str().to_owned()).await.map_err(|e| {
                // frb appends the Dart stack trace after an empty line.
                let message = e.to_string();
                let message = message.rsplit_once("\n\n").map_or(&*message, |(m, _)| m);
                OxHttpError::OxHttpUnknownError(format!("The DNS resolver failed: {message}"))
            })?;
            let addresses: Vec<_> = addresses
                .iter()
                .filter_map(|address| {
                    parse_socket_addr(address)
                        .inspect_err(|e| log::warn!("Ignored a result of the DNS resolver: {e}"))
                        .ok()
                })
                .collect();

            Ok(Box::new(addresses.into_iter()) as Addrs)
        })
    }
}

/// Creates DNS settings with fixed entries.
#[frb(sync)]
pub fn create_static_resolver_sync(settings: StaticDnsSettings) -> DnsSettings {
    DnsSettings::StaticDns(settings)
}

/// Creates DNS settings that resolve host names with the Dart `resolver`.
#[frb(sync)]
pub fn create_dynamic_resolver_sync(
    resolver: impl Fn(String) -> DartFnFuture<anyhow::Result<Vec<String>>> + 'static + Send + Sync,
) -> DnsSettings {
    DnsSettings::DynamicDns(DynamicDnsSettings {
        resolver: Arc::new(resolver),
    })
}

#[cfg(all(test, feature = "http3"))]
mod tests {
    use super::*;
    use crate::utils::test_server::quic_server;
    use std::time::Duration;

    #[tokio::test]
    async fn lets_http3_servers_send_a_full_window_ahead() {
        let (server, url) = quic_server();
        let client = RequestClient::new(ClientSettings {
            http_version_pref: HttpVersionPref::Http3,
            tls_settings: Some(TlsSettings {
                root_cert_source: RootCertSource::None,
                trusted_root_certificates: vec![],
                verify_certificates: false,
                certificate_pins: vec![],
                client_certificate: None,
                min_tls_version: None,
                max_tls_version: None,
                sni: true,
            }),
            ..ClientSettings::default()
        })
        .unwrap();
        let request = client.client.get(&url).version(reqwest::Version::HTTP_3);
        let mut request = Box::pin(request.send());

        // From then on the request is not polled, so that nothing reads the stream.
        let (_connection, mut stream) = tokio::select! {
            response = &mut request => panic!("{response:?}"),
            accepted = async {
                let connection = server.accept().await.unwrap().await.unwrap();
                let (stream, _) = connection.accept_bi().await.unwrap();
                (connection, stream)
            } => accepted,
        };
        let mut sent = 0;
        let chunk = [0; 64 * 1024];
        // Loops until the window is full.
        while let Ok(length) =
            tokio::time::timeout(Duration::from_secs(1), stream.write(&chunk)).await
        {
            sent += length.unwrap() as u64;
        }
        assert_eq!(sent, HTTP3_STREAM_WINDOW);
    }
}

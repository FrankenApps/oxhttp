//! Read access to a client's cookies, e.g. to persist them.
//! Cookies are supplied with `CookieSettings::cookies` when the client is created.
use flutter_rust_bridge::{for_generated::anyhow, frb};

use crate::api::client::RequestClient;

/// A cookie as stored by a client.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StoredCookie {
    pub name: String,
    pub value: String,
    /// The host (if `host_only`) or the domain the cookie belongs to.
    pub domain: String,
    /// Whether the cookie is only sent to `domain` itself and not to its subdomains.
    pub host_only: bool,
    pub path: String,
    pub secure: bool,
    pub http_only: bool,
    pub same_site: Option<CookieSameSite>,
    /// The expiry in milliseconds since the Unix epoch, or `None` for a session cookie.
    pub expires: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CookieSameSite {
    Strict,
    Lax,
    None,
}

/// Returns the unexpired cookies of the client, in no particular order.
#[frb(sync)]
pub fn get_cookies(client: &RequestClient) -> anyhow::Result<Vec<StoredCookie>> {
    match &client.cookie_jar {
        Some(jar) => Ok(jar.cookies()),
        None => anyhow::bail!("The client does not store cookies"),
    }
}

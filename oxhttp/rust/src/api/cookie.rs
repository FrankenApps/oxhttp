//! Access to a client's cookies, e.g. to persist them or to remove them on a logout.
//! Cookies can also be supplied with `CookieSettings::cookies` when the client is created.
use flutter_rust_bridge::{for_generated::anyhow, frb};

use crate::api::client::RequestClient;
use crate::utils::cookie_jar::CookieJar;

/// A cookie as stored by a client.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StoredCookie {
    /// The cookie name.
    pub name: String,
    /// The cookie value.
    pub value: String,
    /// The host (if `host_only`) or the domain the cookie belongs to.
    pub domain: String,
    /// Whether the cookie is only sent to `domain` itself and not to its subdomains.
    pub host_only: bool,
    /// The path the cookie is sent to, including its subpaths.
    pub path: String,
    /// Whether the cookie is only sent over secure connections.
    pub secure: bool,
    /// Whether the cookie is hidden from scripts; stored for completeness.
    pub http_only: bool,
    /// The `SameSite` attribute.
    pub same_site: Option<CookieSameSite>,
    /// The expiry in milliseconds since the Unix epoch, or `None` for a session cookie.
    pub expires: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
/// The `SameSite` attribute of a cookie.
pub enum CookieSameSite {
    /// `SameSite=Strict`.
    Strict,
    /// `SameSite=Lax`.
    Lax,
    /// `SameSite=None`.
    None,
}

/// Returns the unexpired cookies of the client, in no particular order.
#[frb(sync)]
pub fn get_cookies(client: &RequestClient) -> anyhow::Result<Vec<StoredCookie>> {
    Ok(cookie_jar(client)?.cookies())
}

/// Stores a cookie, replacing the one with the same name, domain and path. An expired cookie
/// removes that one. Fails if the cookie is invalid.
#[frb(sync)]
pub fn add_cookie(client: &RequestClient, cookie: StoredCookie) -> anyhow::Result<()> {
    cookie_jar(client)?.add(cookie).map_err(anyhow::Error::msg)
}

/// Removes the cookie with this name, domain and path and returns whether it existed.
#[frb(sync)]
pub fn remove_cookie(
    client: &RequestClient,
    name: String,
    domain: String,
    path: String,
) -> anyhow::Result<bool> {
    Ok(cookie_jar(client)?.remove(&name, &domain, &path))
}

/// Removes all cookies of the client.
#[frb(sync)]
pub fn remove_all_cookies(client: &RequestClient) -> anyhow::Result<()> {
    cookie_jar(client)?.clear();
    Ok(())
}

/// Returns the cookies of `client`; fails if it does not store any.
fn cookie_jar(client: &RequestClient) -> anyhow::Result<&CookieJar> {
    client
        .cookie_jar
        .as_deref()
        .ok_or_else(|| anyhow::anyhow!("The client does not store cookies"))
}

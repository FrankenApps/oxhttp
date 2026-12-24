//! A cookie jar that reqwest uses and Dart can read.
//!
//! It wraps the `cookie_store` crate, which reqwest's `Jar` uses as well, but unlike `Jar`
//! allows reading the cookies and filling the store with stored cookies.
//! Persisting the cookies is up to the Dart side.
use std::sync::Mutex;

use cookie::time::OffsetDateTime;
use cookie::SameSite;
use cookie_store::{CookieDomain, CookieExpiration, CookieStore, RawCookie};
use reqwest::header::HeaderValue;
use reqwest::Url;

use crate::api::cookie::{CookieSameSite, StoredCookie};
use crate::utils::public_suffix::is_public_suffix;

/// A client's cookies, shared between reqwest and `get_cookies`.
#[derive(Debug, Default)]
pub(crate) struct CookieJar(Mutex<CookieStore>);

impl CookieJar {
    /// Creates a jar holding `cookies`, e.g. cookies persisted by a previous client.
    /// Expired cookies are ignored. Domain cookies of a public suffix become host-only.
    pub(crate) fn new(cookies: Vec<StoredCookie>) -> Result<Self, String> {
        let mut store = CookieStore::default();
        for cookie in cookies {
            insert(&mut store, cookie)?;
        }
        Ok(CookieJar(Mutex::new(store)))
    }

    /// Stores `cookie`, replacing the one with the same name, domain and path. An expired
    /// cookie removes that one. Domain cookies of a public suffix become host-only.
    pub(crate) fn add(&self, cookie: StoredCookie) -> Result<(), String> {
        insert(&mut self.0.lock().unwrap(), cookie)
    }

    /// Removes the cookie with this name, domain and path and returns whether it existed.
    pub(crate) fn remove(&self, name: &str, domain: &str, path: &str) -> bool {
        let domain = domain.to_ascii_lowercase();
        let removed = self.0.lock().unwrap().remove(&domain, path, name);
        removed.is_some_and(|cookie| !cookie.is_expired())
    }

    /// Removes all cookies.
    pub(crate) fn clear(&self) {
        self.0.lock().unwrap().clear();
    }

    /// Returns the unexpired cookies.
    pub(crate) fn cookies(&self) -> Vec<StoredCookie> {
        let store = self.0.lock().unwrap();
        store
            .iter_unexpired()
            .filter_map(to_stored_cookie)
            .collect()
    }
}

/// The same as reqwest's `Jar`.
impl reqwest::cookie::CookieStore for CookieJar {
    /// Stores the cookies of the `Set-Cookie` headers received from `url`.
    fn set_cookies(&self, cookie_headers: &mut dyn Iterator<Item = &HeaderValue>, url: &Url) {
        let cookies = cookie_headers.filter_map(|header| {
            let header = std::str::from_utf8(header.as_bytes()).ok()?;
            let cookie = RawCookie::parse(header).ok()?.into_owned();
            without_public_suffix(cookie, url)
        });
        self.0.lock().unwrap().store_response_cookies(cookies, url);
    }

    /// Returns the `Cookie` header for a request to `url`, if any cookie matches.
    fn cookies(&self, url: &Url) -> Option<HeaderValue> {
        let header = self
            .0
            .lock()
            .unwrap()
            .get_request_values(url)
            .map(|(name, value)| format!("{name}={value}"))
            .collect::<Vec<_>>()
            .join("; ");
        if header.is_empty() {
            return None;
        }
        HeaderValue::from_bytes(header.as_bytes()).ok()
    }
}

/// Inserts `cookie` into `store` as if its domain had sent it.
fn insert(store: &mut CookieStore, cookie: StoredCookie) -> Result<(), String> {
    validate(&cookie)?;
    // A Domain attribute makes it a domain cookie, without one it is host-only.
    let url = Url::parse(&format!("https://{}{}", cookie.domain, cookie.path))
        .map_err(|e| format!("Invalid domain of cookie {}: {e}", cookie.name))?;
    let Some(raw) = without_public_suffix(to_raw_cookie(cookie)?, &url) else {
        return Ok(());
    };
    match store.insert_raw(&raw, &url) {
        Ok(_) | Err(cookie_store::CookieError::Expired) => Ok(()),
        Err(e) => Err(format!("Invalid cookie {}: {e}", raw.name())),
    }
}

/// Returns `None` for a cookie from `url` that would be sent to every domain below a public
/// suffix, e.g. with `Domain=co.uk`. A cookie from the suffix itself loses its `Domain`
/// attribute, which makes it host-only (RFC 6265, section 5.3, step 5).
// Not the check of `cookie_store`: it needs a list that is parsed at runtime, and it accepts
// top-level domains that are not on the list, e.g. `Domain=internal`.
fn without_public_suffix(mut cookie: RawCookie<'static>, url: &Url) -> Option<RawCookie<'static>> {
    // The store rejects invalid domains and those that do not match `url`.
    if let Ok(CookieDomain::Suffix(domain)) = CookieDomain::try_from(&cookie) {
        if is_public_suffix(&domain) {
            if url.host_str() != Some(&domain) {
                log::debug!(
                    "Ignored cookie {} for the public suffix {domain}",
                    cookie.name()
                );
                return None;
            }
            cookie.unset_domain();
        }
    }
    Some(cookie)
}

/// Converts a cookie of the store, or `None` for one without a domain.
fn to_stored_cookie(cookie: &cookie_store::Cookie<'static>) -> Option<StoredCookie> {
    let (domain, host_only) = match &cookie.domain {
        CookieDomain::HostOnly(host) => (host.clone(), true),
        CookieDomain::Suffix(domain) => (domain.clone(), false),
        // Never stored: a missing or empty Domain attribute becomes HostOnly.
        CookieDomain::NotPresent | CookieDomain::Empty => return None,
    };
    let expires = match &cookie.expires {
        CookieExpiration::AtUtc(time) => Some((time.unix_timestamp_nanos() / 1_000_000) as i64),
        CookieExpiration::SessionEnd => None,
    };
    Some(StoredCookie {
        name: cookie.name().to_owned(),
        value: cookie.value().to_owned(),
        domain,
        host_only,
        path: String::from(&cookie.path),
        secure: cookie.secure().unwrap_or(false),
        http_only: cookie.http_only().unwrap_or(false),
        same_site: cookie.same_site().map(|same_site| match same_site {
            SameSite::Strict => CookieSameSite::Strict,
            SameSite::Lax => CookieSameSite::Lax,
            SameSite::None => CookieSameSite::None,
        }),
        expires,
    })
}

/// Converts `cookie` into the form of a `Set-Cookie` header.
fn to_raw_cookie(cookie: StoredCookie) -> Result<RawCookie<'static>, String> {
    let mut raw = RawCookie::build((cookie.name, cookie.value))
        .path(cookie.path)
        .secure(cookie.secure)
        .http_only(cookie.http_only);
    if !cookie.host_only {
        raw = raw.domain(cookie.domain);
    }
    if let Some(same_site) = cookie.same_site {
        raw = raw.same_site(match same_site {
            CookieSameSite::Strict => SameSite::Strict,
            CookieSameSite::Lax => SameSite::Lax,
            CookieSameSite::None => SameSite::None,
        });
    }
    if let Some(expires) = cookie.expires {
        let expires = OffsetDateTime::from_unix_timestamp_nanos(i128::from(expires) * 1_000_000)
            .map_err(|e| e.to_string())?;
        raw = raw.expires(expires);
    }
    Ok(raw.build())
}

/// Rejects cookies that could not have come from a `Set-Cookie` header.
/// The Dart side checks the same.
fn validate(cookie: &StoredCookie) -> Result<(), String> {
    let name = &cookie.name;
    let is_invalid = |s: &str, extra: &[char]| {
        s.chars()
            .any(|c| c == ';' || c.is_ascii_control() || extra.contains(&c))
    };
    if name.is_empty() || is_invalid(name, &['=']) || name.trim() != name {
        return Err(format!("Invalid cookie name: {name:?}"));
    }
    if is_invalid(&cookie.value, &[]) {
        return Err(format!("Invalid value of cookie {name}"));
    }
    let domain = &cookie.domain;
    let parsed_host = Url::parse(&format!("http://{domain}/"))
        .ok()
        .and_then(|url| url.host_str().map(str::to_owned));
    if domain.starts_with('.') || parsed_host.as_deref() != Some(&domain.to_ascii_lowercase()) {
        return Err(format!("Invalid domain of cookie {name}: {domain:?}"));
    }
    if !cookie.path.starts_with('/') || is_invalid(&cookie.path, &[]) {
        return Err(format!("Invalid path of cookie {name}: {:?}", cookie.path));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use reqwest::cookie::CookieStore as _;

    /// Creates a session cookie with the path `/`.
    fn cookie(name: &str, domain: &str, host_only: bool) -> StoredCookie {
        StoredCookie {
            name: name.to_owned(),
            value: "1".to_owned(),
            domain: domain.to_owned(),
            host_only,
            path: "/".to_owned(),
            secure: false,
            http_only: false,
            same_site: None,
            expires: None,
        }
    }

    /// Parses `url`.
    fn url(url: &str) -> Url {
        Url::parse(url).unwrap()
    }

    /// Stores `headers` as `Set-Cookie` headers received from `from`.
    fn set(jar: &CookieJar, from: &str, headers: &[&str]) {
        let headers: Vec<HeaderValue> = headers
            .iter()
            .map(|h| HeaderValue::from_str(h).unwrap())
            .collect();
        jar.set_cookies(&mut headers.iter(), &url(from));
    }

    /// The cookies sent to `to`, sorted.
    fn sent(jar: &CookieJar, to: &str) -> Vec<String> {
        let mut sent: Vec<String> = reqwest::cookie::CookieStore::cookies(jar, &url(to))
            .map(|h| h.to_str().unwrap().split("; ").map(str::to_owned).collect())
            .unwrap_or_default();
        sent.sort();
        sent
    }

    /// Returns the stored cookie named `name`.
    fn by_name(jar: &CookieJar, name: &str) -> StoredCookie {
        jar.cookies().into_iter().find(|c| c.name == name).unwrap()
    }

    #[test]
    fn round_trips_all_attributes() {
        let expires = 4_102_444_800_000; // 2100-01-01
        let cookie = StoredCookie {
            path: "/api".to_owned(),
            secure: true,
            http_only: true,
            same_site: Some(CookieSameSite::Strict),
            expires: Some(expires),
            ..cookie("session", "example.com", false)
        };
        let jar = CookieJar::new(vec![cookie.clone()]).unwrap();
        assert_eq!(jar.cookies(), [cookie]);
    }

    #[test]
    fn parses_set_cookie_headers() {
        let jar = CookieJar::default();
        set(
            &jar,
            "https://example.com/account/login",
            &[
                "session=abc; HttpOnly; SameSite=Strict",
                "shared=x; Domain=.example.com; Expires=Fri, 01 Jan 2100 00:00:00 GMT",
                "foreign=1; Domain=other.com",
            ],
        );
        assert_eq!(jar.cookies().len(), 2);
        assert_eq!(
            by_name(&jar, "session"),
            StoredCookie {
                value: "abc".to_owned(),
                path: "/account".to_owned(),
                http_only: true,
                same_site: Some(CookieSameSite::Strict),
                ..cookie("session", "example.com", true)
            }
        );
        let shared = by_name(&jar, "shared");
        assert_eq!(shared.domain, "example.com");
        assert!(!shared.host_only);
        assert_eq!(shared.expires, Some(4_102_444_800_000));
    }

    #[test]
    fn sends_matching_cookies() {
        let jar = CookieJar::new(vec![
            cookie("host", "example.com", true),
            cookie("domain", "example.com", false),
            StoredCookie {
                path: "/account".to_owned(),
                ..cookie("account", "example.com", true)
            },
            StoredCookie {
                secure: true,
                ..cookie("secure", "example.com", true)
            },
        ])
        .unwrap();

        assert_eq!(sent(&jar, "http://example.com/"), ["domain=1", "host=1"]);
        assert_eq!(sent(&jar, "http://www.example.com/"), ["domain=1"]);
        assert!(sent(&jar, "http://notexample.com/").is_empty());
        assert_eq!(
            sent(&jar, "http://example.com/account/settings"),
            ["account=1", "domain=1", "host=1"]
        );
        assert_eq!(
            sent(&jar, "https://example.com/"),
            ["domain=1", "host=1", "secure=1"]
        );
    }

    #[test]
    fn replaces_and_removes_cookies() {
        let jar = CookieJar::new(vec![cookie("a", "example.com", true)]).unwrap();
        set(&jar, "http://example.com/", &["b=1", "a=2"]);
        assert_eq!(sent(&jar, "http://example.com/"), ["a=2", "b=1"]);

        set(
            &jar,
            "http://example.com/",
            &["a=; Max-Age=0", "b=; Max-Age=0"],
        );
        assert!(jar.cookies().is_empty());

        let expired = StoredCookie {
            expires: Some(0),
            ..cookie("old", "example.com", true)
        };
        assert!(CookieJar::new(vec![expired]).unwrap().cookies().is_empty());
    }

    #[test]
    fn adds_cookies() {
        let jar = CookieJar::default();
        set(&jar, "http://example.com/", &["a=server"]);
        jar.add(cookie("a", "example.com", true)).unwrap();
        jar.add(cookie("b", "EXAMPLE.com", false)).unwrap();
        jar.add(cookie("suffix", "co.uk", false)).unwrap();
        assert!(by_name(&jar, "suffix").host_only);
        assert_eq!(sent(&jar, "http://example.com/"), ["a=1", "b=1"]);
        assert_eq!(sent(&jar, "http://www.example.com/"), ["b=1"]);

        assert!(jar.add(cookie("a=b", "example.com", true)).is_err());
        let expired = StoredCookie {
            expires: Some(0),
            ..cookie("a", "example.com", true)
        };
        jar.add(expired.clone()).unwrap();
        assert_eq!(sent(&jar, "http://example.com/"), ["b=1"]);
        // There is none left to replace.
        jar.add(expired).unwrap();
    }

    #[test]
    fn removes_exactly_one_cookie() {
        let api = StoredCookie {
            path: "/api".to_owned(),
            ..cookie("a", "example.com", true)
        };
        let jar = CookieJar::new(vec![
            cookie("a", "example.com", false),
            cookie("a", "www.example.com", true),
            cookie("b", "example.com", true),
            api,
        ])
        .unwrap();
        assert!(!jar.remove("a", "example.com", "/other"));
        assert!(!jar.remove("a", "other.com", "/"));
        assert!(!jar.remove("c", "example.com", "/"));
        assert_eq!(jar.cookies().len(), 4);

        assert!(jar.remove("a", "Example.com", "/"));
        assert!(!jar.remove("a", "example.com", "/"));
        assert_eq!(sent(&jar, "http://example.com/api"), ["a=1", "b=1"]);
        assert_eq!(sent(&jar, "http://www.example.com/"), ["a=1"]);

        // The store keeps cookies that the server removed as expired ones.
        set(&jar, "http://example.com/", &["b=; Max-Age=0"]);
        assert!(!jar.remove("b", "example.com", "/"));
    }

    #[test]
    fn removes_all_cookies() {
        let jar = CookieJar::new(vec![
            cookie("a", "example.com", true),
            cookie("b", "other.com", false),
        ])
        .unwrap();
        jar.clear();
        assert!(jar.cookies().is_empty());
        set(&jar, "http://example.com/", &["c=1"]);
        assert_eq!(sent(&jar, "http://example.com/"), ["c=1"]);
    }

    #[test]
    fn ignores_cookies_for_public_suffixes() {
        for (host, domain) in [
            ("shop.co.uk", "co.uk"),
            ("shop.co.uk", ".co.uk"),
            ("shop.co.uk", "..co.uk"),
            ("shop.co.uk", "CO.UK"),
            ("shop.co.uk", " co.uk "),
            // Full-width letters and dot, which IDNA maps to ASCII.
            ("shop.co.uk", "ｃｏ．ｕｋ"),
            ("shop.co.uk", "uk"),
            ("a.b.shop.co.uk", "co.uk"),
            ("shop.co.uk.", "co.uk."),
            ("user.github.io", "github.io"),
            ("shop.any.ck", "any.ck"),
            ("www.ck", "ck"),
            ("shop.公司.cn", "公司.cn"),
            ("shop.公司.cn", "xn--55qx5d.cn"),
            // Not on the list.
            ("printer.internal", "internal"),
            ("app.localhost", "localhost"),
        ] {
            let jar = CookieJar::default();
            let from = format!("https://{host}/");
            let header = format!("a=1; Domain={domain}");
            let header = HeaderValue::from_bytes(header.as_bytes()).unwrap();
            jar.set_cookies(&mut [header].iter(), &url(&from));
            assert!(jar.cookies().is_empty(), "{host}: {domain}");
            assert!(sent(&jar, &from).is_empty(), "{host}: {domain}");
        }
    }

    #[test]
    fn stores_cookies_for_domains_below_public_suffixes() {
        for (host, domain, other) in [
            ("www.shop.co.uk", "shop.co.uk", "pay.shop.co.uk"),
            ("shop.co.uk", ".shop.co.uk", "pay.shop.co.uk"),
            ("a.user.github.io", "user.github.io", "b.user.github.io"),
            ("a.shop.any.ck", "shop.any.ck", "b.shop.any.ck"),
            // Exceptions to the wildcards `*.ck` and `*.kawasaki.jp`.
            ("a.www.ck", "www.ck", "b.www.ck"),
            ("a.city.kawasaki.jp", "city.kawasaki.jp", "city.kawasaki.jp"),
            ("a.shop.公司.cn", "shop.公司.cn", "b.shop.公司.cn"),
            ("a.printer.internal", "printer.internal", "printer.internal"),
        ] {
            let jar = CookieJar::default();
            let header = format!("a=1; Domain={domain}");
            let header = HeaderValue::from_bytes(header.as_bytes()).unwrap();
            jar.set_cookies(&mut [header].iter(), &url(&format!("https://{host}/")));
            assert!(!by_name(&jar, "a").host_only, "{host}: {domain}");
            assert_eq!(sent(&jar, &format!("https://{other}/")), ["a=1"], "{host}");
        }
    }

    #[test]
    fn makes_cookies_of_a_public_suffix_host_only() {
        for (host, domain) in [
            ("github.io", "github.io"),
            ("co.uk", ".CO.UK"),
            ("localhost", "localhost"),
            ("xn--55qx5d.cn", "公司.cn"),
        ] {
            let jar = CookieJar::default();
            let from = format!("http://{host}/");
            let header = format!("a=1; Domain={domain}");
            let header = HeaderValue::from_bytes(header.as_bytes()).unwrap();
            jar.set_cookies(&mut [header].iter(), &url(&from));
            assert_eq!(jar.cookies(), [cookie("a", host, true)]);
            assert_eq!(sent(&jar, &from), ["a=1"]);
            assert!(sent(&jar, &format!("http://sub.{host}/")).is_empty());

            // The server can remove it the way it was set.
            let header = format!("a=; Max-Age=0; Domain={domain}");
            let header = HeaderValue::from_bytes(header.as_bytes()).unwrap();
            jar.set_cookies(&mut [header].iter(), &url(&from));
            assert!(jar.cookies().is_empty(), "{host}");
        }
    }

    #[test]
    fn keeps_cookies_without_a_domain_on_public_suffixes() {
        let jar = CookieJar::default();
        set(&jar, "http://localhost/", &["a=1", "b=2; Domain="]);
        set(&jar, "http://127.0.0.1/", &["c=3; Domain=127.0.0.1"]);
        assert_eq!(sent(&jar, "http://localhost/"), ["a=1", "b=2"]);
        assert_eq!(sent(&jar, "http://127.0.0.1/"), ["c=3"]);
    }

    #[test]
    fn makes_supplied_cookies_of_public_suffixes_host_only() {
        let jar = CookieJar::new(vec![
            cookie("suffix", "co.uk", false),
            cookie("domain", "shop.co.uk", false),
        ])
        .unwrap();
        assert!(by_name(&jar, "suffix").host_only);
        assert!(!by_name(&jar, "domain").host_only);
        assert_eq!(sent(&jar, "http://www.shop.co.uk/"), ["domain=1"]);
        assert_eq!(sent(&jar, "http://co.uk/"), ["suffix=1"]);
    }

    #[test]
    fn validates_supplied_cookies() {
        for invalid in [
            cookie("a", "", true),
            cookie("a", ".example.com", true),
            cookie("a", "exa mple.com", true),
            cookie("a=b", "example.com", true),
            cookie("", "example.com", true),
            StoredCookie {
                value: "a;b".to_owned(),
                ..cookie("a", "example.com", true)
            },
            StoredCookie {
                path: "api".to_owned(),
                ..cookie("a", "example.com", true)
            },
        ] {
            assert!(CookieJar::new(vec![invalid]).is_err());
        }
        // Values may contain spaces, which servers can set as well.
        let spaced = StoredCookie {
            value: "a b".to_owned(),
            ..cookie("a", "example.com", true)
        };
        assert!(CookieJar::new(vec![spaced]).is_ok());
    }
}

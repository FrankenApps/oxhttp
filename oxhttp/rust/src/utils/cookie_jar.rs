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

/// A client's cookies, shared between reqwest and `get_cookies`.
#[derive(Debug, Default)]
pub(crate) struct CookieJar(Mutex<CookieStore>);

impl CookieJar {
    /// Creates a jar holding `cookies`, e.g. cookies persisted by a previous client.
    /// Expired cookies are ignored.
    pub(crate) fn new(cookies: Vec<StoredCookie>) -> Result<Self, String> {
        let mut store = CookieStore::default();
        for cookie in cookies {
            validate(&cookie)?;
            // Insert the cookie as if `url` had sent it: a Domain attribute makes it a domain
            // cookie, without one it is host-only.
            let url = Url::parse(&format!("https://{}{}", cookie.domain, cookie.path))
                .map_err(|e| format!("Invalid domain of cookie {}: {e}", cookie.name))?;
            let raw = to_raw_cookie(cookie)?;
            match store.insert_raw(&raw, &url) {
                Ok(_) | Err(cookie_store::CookieError::Expired) => {}
                Err(e) => return Err(format!("Invalid cookie {}: {e}", raw.name())),
            }
        }
        Ok(CookieJar(Mutex::new(store)))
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
            RawCookie::parse(header).ok().map(RawCookie::into_owned)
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

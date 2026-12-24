//! The proxies configured in the settings of the operating system.
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "android", test))]
use reqwest::Url;

/// Returns the proxy that applies the current settings of the operating system to each
/// request, or `None` where only environment variables are supported.
///
/// Fails on Android if the app does not use `oxhttp_flutter`.
pub(crate) fn system_proxy() -> Result<Option<reqwest::Proxy>, String> {
    #[cfg(target_os = "android")]
    if jni::JavaVM::singleton().is_err() {
        return Err("The system proxy requires the oxhttp_flutter package on Android".to_string());
    }

    #[cfg(any(target_os = "macos", target_os = "ios", target_os = "android"))]
    return Ok(Some(reqwest::Proxy::custom(|url| {
        // Android runs the script of an automatic configuration.
        let proxy = tokio::task::block_in_place(|| platform::find_proxy(url));
        if let Some(proxy) = &proxy {
            log::debug!("Using the system proxy {proxy}");
        }
        proxy
    })));

    #[cfg(not(any(target_os = "macos", target_os = "ios", target_os = "android")))]
    Ok(None)
}

/// Returns the URL of a proxy; `None` if it is invalid.
#[cfg(any(target_os = "macos", target_os = "ios", target_os = "android", test))]
fn proxy_url(is_socks: bool, host: &str, port: i32) -> Option<Url> {
    // The proxy resolves the host names, as with HTTP.
    let scheme = if is_socks { "socks5h" } else { "http" };
    let port = u16::try_from(port).ok().filter(|port| *port != 0)?;
    let url = if host.contains(':') && !host.starts_with('[') {
        format!("{scheme}://[{host}]:{port}")
    } else {
        format!("{scheme}://{host}:{port}")
    };
    let url = Url::parse(&url);
    if url.is_err() {
        log::warn!("Ignoring the invalid system proxy {host}:{port}");
    }
    url.ok()
}

/// The proxies of iOS and macOS, from CFNetwork.
#[cfg(any(target_os = "macos", target_os = "ios"))]
mod platform {
    use core_foundation::array::{CFArray, CFArrayRef};
    use core_foundation::base::{CFType, TCFType};
    use core_foundation::dictionary::{CFDictionary, CFDictionaryRef};
    use core_foundation::number::CFNumber;
    use core_foundation::string::{CFString, CFStringRef};
    use core_foundation::url::{CFURLRef, CFURL};
    use reqwest::Url;

    use super::proxy_url;

    #[link(name = "CFNetwork", kind = "framework")]
    extern "C" {
        static kCFProxyTypeKey: CFStringRef;
        static kCFProxyHostNameKey: CFStringRef;
        static kCFProxyPortNumberKey: CFStringRef;
        static kCFProxyTypeNone: CFStringRef;
        static kCFProxyTypeHTTP: CFStringRef;
        static kCFProxyTypeHTTPS: CFStringRef;
        static kCFProxyTypeSOCKS: CFStringRef;

        /// Returns the current proxy settings, or null.
        fn CFNetworkCopySystemProxySettings() -> CFDictionaryRef;
        /// Returns the proxies for a URL in order of preference.
        fn CFNetworkCopyProxiesForURL(url: CFURLRef, settings: CFDictionaryRef) -> CFArrayRef;
    }

    /// Returns the proxy for `url`, or `None` to connect directly.
    pub(super) fn find_proxy(url: &Url) -> Option<Url> {
        // SAFETY: The function returns null or a dictionary that the caller owns.
        let settings = unsafe {
            let settings = CFNetworkCopySystemProxySettings();
            if settings.is_null() {
                return None;
            }
            CFDictionary::wrap_under_create_rule(settings)
        };
        find_proxy_in(&settings, url)
    }

    /// Returns the proxy for `url` according to `settings`.
    pub(super) fn find_proxy_in(
        settings: &CFDictionary<CFString, CFType>,
        url: &Url,
    ) -> Option<Url> {
        let url = cf_url(url)?;
        // SAFETY: Both arguments are valid; the caller owns the returned array of
        // dictionaries with string keys. The constants are never released.
        let (proxies, type_key, host_key, port_key, direct, http, https, socks) = unsafe {
            let proxies = CFNetworkCopyProxiesForURL(
                url.as_concrete_TypeRef(),
                settings.as_concrete_TypeRef(),
            );
            if proxies.is_null() {
                return None;
            }
            (
                CFArray::<CFDictionary<CFString, CFType>>::wrap_under_create_rule(proxies),
                CFString::wrap_under_get_rule(kCFProxyTypeKey),
                CFString::wrap_under_get_rule(kCFProxyHostNameKey),
                CFString::wrap_under_get_rule(kCFProxyPortNumberKey),
                CFString::wrap_under_get_rule(kCFProxyTypeNone),
                CFString::wrap_under_get_rule(kCFProxyTypeHTTP),
                CFString::wrap_under_get_rule(kCFProxyTypeHTTPS),
                CFString::wrap_under_get_rule(kCFProxyTypeSOCKS),
            )
        };

        for proxy in proxies.iter() {
            let string = |key: &CFString| proxy.find(key)?.downcast::<CFString>();
            let kind = string(&type_key)?;
            if kind == direct {
                return None;
            }
            // `HTTPS` is the proxy for such URLs, which itself is reached over HTTP.
            if kind == http || kind == https || kind == socks {
                let host = string(&host_key)?.to_string();
                let port = proxy.find(&port_key)?.downcast::<CFNumber>()?.to_i32()?;
                return proxy_url(kind == socks, &host, port);
            }
            log::warn!("Ignoring the system proxy: {kind} is not supported");
        }
        None
    }

    /// Converts the scheme and authority of `url`, which are all that matters.
    fn cf_url(url: &Url) -> Option<CFURL> {
        use core_foundation::base::kCFAllocatorDefault;
        use core_foundation::url::CFURLCreateWithString;

        let origin = CFString::new(&url.origin().ascii_serialization());
        // SAFETY: The function returns null or a URL that the caller owns.
        unsafe {
            let url = CFURLCreateWithString(
                kCFAllocatorDefault,
                origin.as_concrete_TypeRef(),
                std::ptr::null(),
            );
            (!url.is_null()).then(|| CFURL::wrap_under_create_rule(url))
        }
    }
}

/// The proxies of Android, from `java.net.ProxySelector`.
#[cfg(target_os = "android")]
mod platform {
    use jni::errors::Error;
    use jni::objects::{JString, JValue};
    use jni::{jni_sig, jni_str, Env, JavaVM};
    use reqwest::Url;

    use super::proxy_url;

    /// Returns the proxy for `url`, or `None` to connect directly.
    pub(super) fn find_proxy(url: &Url) -> Option<Url> {
        let origin = url.origin().ascii_serialization();
        let (is_socks, host, port) = JavaVM::singleton()
            .and_then(|vm| vm.attach_current_thread(|env| select(env, &origin)))
            .unwrap_or_else(|e| {
                log::warn!("Ignoring the system proxy: {e:?}");
                None
            })?;
        proxy_url(is_socks, &host, port)
    }

    /// Asks the `ProxySelector` of the app for the preferred proxy of `origin`. Returns
    /// whether it is a SOCKS proxy, its host and its port, or `None` to connect directly.
    fn select(env: &mut Env, origin: &str) -> Result<Option<(bool, String, i32)>, Error> {
        let selector = env
            .call_static_method(
                jni_str!("java/net/ProxySelector"),
                jni_str!("getDefault"),
                jni_sig!("()Ljava/net/ProxySelector;"),
                &[],
            )?
            .l()?;
        if selector.is_null() {
            return Ok(None);
        }
        let origin = env.new_string(origin)?;
        let uri = env
            .call_static_method(
                jni_str!("java/net/URI"),
                jni_str!("create"),
                jni_sig!("(Ljava/lang/String;)Ljava/net/URI;"),
                &[JValue::Object(&origin)],
            )?
            .l()?;
        let proxies = env
            .call_method(
                &selector,
                jni_str!("select"),
                jni_sig!("(Ljava/net/URI;)Ljava/util/List;"),
                &[JValue::Object(&uri)],
            )?
            .l()?;
        if env
            .call_method(&proxies, jni_str!("isEmpty"), jni_sig!("()Z"), &[])?
            .z()?
        {
            return Ok(None);
        }
        let proxy = env
            .call_method(
                &proxies,
                jni_str!("get"),
                jni_sig!("(I)Ljava/lang/Object;"),
                &[JValue::Int(0)],
            )?
            .l()?;

        // `DIRECT`, `HTTP` or `SOCKS`.
        let kind = env
            .call_method(
                &proxy,
                jni_str!("type"),
                jni_sig!("()Ljava/net/Proxy$Type;"),
                &[],
            )?
            .l()?;
        let kind = env
            .call_method(
                &kind,
                jni_str!("name"),
                jni_sig!("()Ljava/lang/String;"),
                &[],
            )?
            .l()?;
        let kind = env.cast_local::<JString>(kind)?.try_to_string(env)?;
        if kind == "DIRECT" {
            return Ok(None);
        }

        let address = env
            .call_method(
                &proxy,
                jni_str!("address"),
                jni_sig!("()Ljava/net/SocketAddress;"),
                &[],
            )?
            .l()?;
        let host = env
            .call_method(
                &address,
                jni_str!("getHostString"),
                jni_sig!("()Ljava/lang/String;"),
                &[],
            )?
            .l()?;
        let host = env.cast_local::<JString>(host)?.try_to_string(env)?;
        let port = env
            .call_method(&address, jni_str!("getPort"), jni_sig!("()I"), &[])?
            .i()?;
        Ok(Some((kind == "SOCKS", host, port)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn creates_proxy_urls() {
        for (is_socks, host, port, expected) in [
            (false, "proxy.test", 8080, Some("http://proxy.test:8080/")),
            (false, "192.0.2.1", 3128, Some("http://192.0.2.1:3128/")),
            (
                false,
                "2001:db8::1",
                8080,
                Some("http://[2001:db8::1]:8080/"),
            ),
            (true, "proxy.test", 1080, Some("socks5h://proxy.test:1080")),
            (false, "not valid", 8080, None),
            (false, "", 8080, None),
            (false, "proxy.test", 0, None),
            (false, "proxy.test", -1, None),
            (false, "proxy.test", 65536, None),
        ] {
            let url = proxy_url(is_socks, host, port);
            assert_eq!(url.as_ref().map(Url::as_str), expected, "{host}:{port}");
        }
    }

    /// The selection by the system from given settings, not from those of this machine.
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    mod apple {
        use core_foundation::array::CFArray;
        use core_foundation::base::{CFType, TCFType};
        use core_foundation::dictionary::CFDictionary;
        use core_foundation::number::CFNumber;
        use core_foundation::string::CFString;

        use super::super::platform::{find_proxy, find_proxy_in};
        use super::*;

        /// Returns the proxy for `url` with the settings `numbers`, `strings` and the
        /// excluded hosts `exceptions`.
        fn find(
            numbers: &[(&str, i32)],
            strings: &[(&str, &str)],
            exceptions: &[&str],
            url: &str,
        ) -> Option<String> {
            let exceptions: Vec<_> = exceptions.iter().map(|host| CFString::new(host)).collect();
            let mut settings: Vec<(CFString, CFType)> = vec![(
                CFString::new("ExceptionsList"),
                CFArray::from_CFTypes(&exceptions)
                    .into_untyped()
                    .as_CFType(),
            )];
            for (key, value) in numbers {
                settings.push((CFString::new(key), CFNumber::from(*value).as_CFType()));
            }
            for (key, value) in strings {
                settings.push((CFString::new(key), CFString::new(value).as_CFType()));
            }
            find_proxy_in(
                &CFDictionary::from_CFType_pairs(&settings),
                &Url::parse(url).unwrap(),
            )
            .map(|url| url.to_string())
        }

        #[test]
        fn selects_the_proxy_of_the_scheme() {
            let find = |url| {
                find(
                    &[
                        ("HTTPEnable", 1),
                        ("HTTPPort", 8080),
                        ("HTTPSEnable", 1),
                        ("HTTPSPort", 8443),
                    ],
                    &[("HTTPProxy", "http.test"), ("HTTPSProxy", "https.test")],
                    &["excluded.test", "*.internal.test"],
                    url,
                )
            };
            assert_eq!(
                find("http://example.com/path?query").as_deref(),
                Some("http://http.test:8080/")
            );
            assert_eq!(
                find("https://example.com:444/").as_deref(),
                Some("http://https.test:8443/")
            );
            assert_eq!(find("http://excluded.test/"), None);
            assert_eq!(find("https://a.internal.test/"), None);
        }

        #[test]
        fn selects_a_socks_proxy() {
            let proxy = find(
                &[("SOCKSEnable", 1), ("SOCKSPort", 1080)],
                &[("SOCKSProxy", "socks.test")],
                &[],
                "https://example.com/",
            );
            assert_eq!(proxy.as_deref(), Some("socks5h://socks.test:1080"));
        }

        #[test]
        fn connects_directly_without_a_supported_proxy() {
            assert_eq!(find(&[], &[], &[], "http://example.com/"), None);
            // A disabled proxy keeps its other settings.
            let disabled = [("HTTPEnable", 0), ("HTTPPort", 8080)];
            let host = [("HTTPProxy", "http.test")];
            assert_eq!(find(&disabled, &host, &[], "http://example.com/"), None);
            let script = [("ProxyAutoConfigURLString", "http://pac.test/proxy.pac")];
            assert_eq!(
                find(
                    &[("ProxyAutoConfigEnable", 1)],
                    &script,
                    &[],
                    "http://example.com/"
                ),
                None
            );
        }

        #[test]
        fn reads_the_settings_of_this_machine() {
            let url = Url::parse("https://example.com/").unwrap();
            // Whether there is a proxy depends on the machine.
            find_proxy(&url);
        }
    }
}

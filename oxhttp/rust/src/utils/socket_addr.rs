//! Normalization of IP addresses given without port.

/// The port reqwest replaces with the default port of the scheme, e.g. 443 for HTTPS.
const FALLBACK_PORT: &'static str = "0";

/// Turns IP addresses into parseable socket addresses.
pub(crate) trait SocketAddrDigester {
    /// Adds the `FALLBACK_PORT` to the end of the string if it doesn't have a port.
    fn digest_ip(self) -> String;
}

impl SocketAddrDigester for String {
    /// Appends the fallback port to a bare IPv4 address or a bare, bracketed IPv6 address.
    fn digest_ip(self) -> String {
        let has_dot = self.contains(".");

        if has_dot && !self.contains(":") {
            // IPv4 without port
            return format!("{self}:{FALLBACK_PORT}");
        }

        if !has_dot && !self.contains("[") {
            // IPv6 without port
            return format!("[{self}]:{FALLBACK_PORT}");
        }

        self
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_digest_ip() {
        assert_eq!("1.2.3.4:5678".to_string().digest_ip(), "1.2.3.4:5678");
        assert_eq!("1.2.3.4".to_string().digest_ip(), "1.2.3.4:0");
        assert_eq!("::1".to_string().digest_ip(), "[::1]:0");
        assert_eq!("[::1]:5678".to_string().digest_ip(), "[::1]:5678");
    }
}

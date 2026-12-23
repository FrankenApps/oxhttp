//! Parsing of IP addresses with an optional port.
use std::net::SocketAddr;

use crate::api::error::OxHttpError;

/// Parses an IPv4 or IPv6 address, the latter with or without brackets.
///
/// The port is 0 unless given; reqwest replaces it with the default port of the scheme.
pub(crate) fn parse_socket_addr(address: &str) -> Result<SocketAddr, OxHttpError> {
    address
        .parse()
        // Not through `IpAddr`, which rejects IPv6 scopes.
        .or_else(|_| format!("{address}:0").parse())
        .or_else(|_| format!("[{address}]:0").parse())
        .map_err(|_| OxHttpError::OxHttpUnknownError(format!("Invalid IP address: {address:?}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_addresses_with_and_without_port() {
        for (address, expected) in [
            ("1.2.3.4", "1.2.3.4:0"),
            ("1.2.3.4:5678", "1.2.3.4:5678"),
            ("::1", "[::1]:0"),
            ("[::1]", "[::1]:0"),
            ("[::1]:5678", "[::1]:5678"),
            ("::ffff:127.0.0.1", "[::ffff:127.0.0.1]:0"),
            ("[::ffff:127.0.0.1]:5678", "[::ffff:127.0.0.1]:5678"),
            ("fe80::1%3", "[fe80::1%3]:0"),
        ] {
            let parsed = parse_socket_addr(address).unwrap();
            assert_eq!(parsed.to_string(), expected, "{address}");
        }
    }

    #[test]
    fn rejects_anything_else() {
        for address in [
            "",
            "localhost",
            "1.2.3",
            "1.2.3.4:",
            "[::1",
            "::1]",
            "1.2.3.4:99999",
        ] {
            let error = parse_socket_addr(address).unwrap_err().to_string();
            assert_eq!(error, format!("Invalid IP address: {address:?}"));
        }
    }
}

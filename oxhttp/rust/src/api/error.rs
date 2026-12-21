//! The errors of HTTP requests.
use crate::api::http::HttpResponseBody;
use std::fmt::Display;

#[derive(Clone, Debug)]
/// An error of an HTTP request.
pub enum OxhttpError {
    /// The request was cancelled.
    OxhttpCancelError,
    /// The request timed out.
    OxhttpTimeoutError,
    /// Following a redirect failed, e.g. the redirect limit was exceeded.
    OxhttpRedirectError,
    /// The server responded with a 4xx or 5xx status: status code, headers and body.
    OxhttpStatusCodeError(u16, Vec<(String, String)>, HttpResponseBody),
    /// The server certificate was rejected.
    OxhttpInvalidCertificateError(String),
    /// The connection could not be established.
    OxhttpConnectionError(String),
    /// Any other error.
    OxhttpUnknownError(String),
}

/// The error sent through a response stream when the request is cancelled.
// Stream errors can only be `anyhow` errors, so the Dart side matches this message.
pub(crate) const STREAM_CANCEL_ERROR: &str = "STREAM_CANCEL_ERROR";

impl Display for OxhttpError {
    /// Writes the variant name and its detail.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            OxhttpError::OxhttpCancelError => write!(f, "OxhttpCancelError"),
            OxhttpError::OxhttpTimeoutError => write!(f, "OxhttpTimeoutError"),
            OxhttpError::OxhttpRedirectError => write!(f, "OxhttpRedirectError"),
            OxhttpError::OxhttpStatusCodeError(i, _, _) => {
                write!(f, "OxhttpStatusCodeError: {i}")
            }
            OxhttpError::OxhttpInvalidCertificateError(d) => {
                write!(f, "OxhttpInvalidCertificateError: {d}")
            }
            OxhttpError::OxhttpConnectionError(e) => write!(f, "OxhttpConnectionError: {e}"),
            OxhttpError::OxhttpUnknownError(e) => write!(f, "{}", e),
        }
    }
}

impl std::error::Error for OxhttpError {}

//! The errors of HTTP requests.
use crate::api::client::Redirect;
use crate::api::http::HttpResponseBody;
use std::fmt::Display;

#[derive(Clone, Debug)]
/// An error of an HTTP request.
pub enum OxHttpError {
    /// The request was cancelled.
    OxHttpCancelError,
    /// The request timed out.
    OxHttpTimeoutError,
    /// The redirect limit was exceeded after following these redirects.
    OxHttpRedirectError(Vec<Redirect>),
    /// The server responded with a 4xx or 5xx status: status code, headers and body.
    OxHttpStatusCodeError(u16, Vec<(String, String)>, HttpResponseBody),
    /// The server certificate was rejected.
    OxHttpInvalidCertificateError(String),
    /// The connection could not be established.
    OxHttpConnectionError(String),
    /// The connection was lost after it was established.
    OxHttpConnectionLostError(String),
    /// A file could not be read or written.
    OxHttpFileError(String),
    /// The file at this path exists and must not be replaced.
    OxHttpFileExistsError(String),
    /// Any other error.
    OxHttpUnknownError(String),
}

/// The error sent through a response stream when the request is cancelled.
// Stream errors can only be `anyhow` errors, so the Dart side matches this message.
pub(crate) const STREAM_CANCEL_ERROR: &str = "STREAM_CANCEL_ERROR";

/// The error sent through a response stream when the request times out.
pub(crate) const STREAM_TIMEOUT_ERROR: &str = "STREAM_TIMEOUT_ERROR";

/// The prefix of the error sent through a response stream when the connection is lost.
pub(crate) const STREAM_CONNECTION_ERROR: &str = "STREAM_CONNECTION_ERROR: ";

impl Display for OxHttpError {
    /// Writes the variant name and its detail.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            OxHttpError::OxHttpCancelError => write!(f, "OxHttpCancelError"),
            OxHttpError::OxHttpTimeoutError => write!(f, "OxHttpTimeoutError"),
            OxHttpError::OxHttpRedirectError(_) => write!(f, "OxHttpRedirectError"),
            OxHttpError::OxHttpStatusCodeError(i, _, _) => {
                write!(f, "OxHttpStatusCodeError: {i}")
            }
            OxHttpError::OxHttpInvalidCertificateError(d) => {
                write!(f, "OxHttpInvalidCertificateError: {d}")
            }
            OxHttpError::OxHttpConnectionError(e) => write!(f, "OxHttpConnectionError: {e}"),
            OxHttpError::OxHttpConnectionLostError(e) => {
                write!(f, "OxHttpConnectionLostError: {e}")
            }
            OxHttpError::OxHttpFileError(e) => write!(f, "OxHttpFileError: {e}"),
            OxHttpError::OxHttpFileExistsError(path) => {
                write!(f, "OxHttpFileExistsError: {path}")
            }
            OxHttpError::OxHttpUnknownError(e) => write!(f, "{}", e),
        }
    }
}

impl std::error::Error for OxHttpError {}

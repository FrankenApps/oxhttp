use crate::api::http::HttpResponseBody;
use std::fmt::Display;

#[derive(Clone, Debug)]
pub enum OxhttpError {
    OxhttpCancelError,
    OxhttpTimeoutError,
    OxhttpRedirectError,
    OxhttpStatusCodeError(u16, Vec<(String, String)>, HttpResponseBody),
    OxhttpInvalidCertificateError(String),
    OxhttpConnectionError(String),
    OxhttpUnknownError(String),
}

// Flutter Rust Bridge only supports anyhow, so we define string constants for the error messages.
pub(crate) const STREAM_CANCEL_ERROR: &str = "STREAM_CANCEL_ERROR";

impl Display for OxhttpError {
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

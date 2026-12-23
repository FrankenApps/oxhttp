//! Recognizes failed and lost connections where reqwest does not.
use std::error::Error;
use std::io::{self, ErrorKind};
use std::iter;

use crate::utils::response_body::WrongLength;

/// Whether `error` occurred because the connection was lost, or because the server broke
/// off the response, after the connection was established.
pub(crate) fn is_connection_lost(error: &reqwest::Error) -> bool {
    let mut from_hyper = false;
    for source in sources(error) {
        if source.is::<WrongLength>() {
            return true;
        }
        if let Some(error) = source.downcast_ref::<hyper::Error>() {
            if error.is_user() {
                // Reading the request body failed, e.g. a file.
                return false;
            }
            if error.is_incomplete_message() || error.is_canceled() || error.is_closed() {
                return true;
            }
            from_hyper = true;
        } else if let Some(error) = source.downcast_ref::<h2::Error>() {
            return error.is_io() || error.is_remote();
        } else if let Some(error) = source.downcast_ref::<io::Error>() {
            // Others come from decompressing the body, e.g. an unexpected end of its data.
            return from_hyper && is_connection_kind(error.kind());
        } else if is_http3_connection_lost(source) {
            return true;
        }
    }
    false
}

/// Whether `error` of an HTTP/3 request occurred while connecting, including the DNS lookup.
#[cfg(feature = "http3")]
pub(crate) fn is_http3_connect_error(error: &reqwest::Error) -> bool {
    // Some errors of connecting are plain strings, so the others are excluded instead.
    let is_other = |source: &(dyn Error + 'static)| {
        if let Some(error) = source.downcast_ref::<reqwest::Error>() {
            // Reading the request body failed, e.g. a file.
            return error.is_body();
        }
        // reqwest boxes this error twice.
        if let Some(error) = source.downcast_ref::<Box<io::Error>>() {
            // The scheme of the URL is not https.
            return error.kind() == ErrorKind::InvalidInput;
        }
        source.is::<h3::error::StreamError>()
    };
    error.is_request() && error.source().is_some() && !sources(error).any(is_other)
}

/// There are no HTTP/3 errors without HTTP/3.
#[cfg(not(feature = "http3"))]
pub(crate) fn is_http3_connect_error(_error: &reqwest::Error) -> bool {
    false
}

/// Returns the `Debug` form of the first cause of `error` that is not from reqwest, whose
/// own errors only tell what it was doing.
pub(crate) fn cause(error: &reqwest::Error) -> String {
    match sources(error).find(|source| !source.is::<reqwest::Error>()) {
        Some(cause) => format!("{cause:?}"),
        None => format!("{error:?}"),
    }
}

/// Returns the causes of `error` from the outermost to the root cause.
fn sources(error: &reqwest::Error) -> impl Iterator<Item = &(dyn Error + 'static)> {
    iter::successors(error.source(), |&error| error.source())
}

/// Whether an I/O error of a socket or its TLS session means that the connection is gone.
fn is_connection_kind(kind: ErrorKind) -> bool {
    matches!(
        kind,
        ErrorKind::BrokenPipe
            | ErrorKind::ConnectionAborted
            | ErrorKind::ConnectionReset
            | ErrorKind::HostUnreachable
            | ErrorKind::NetworkDown
            | ErrorKind::NetworkUnreachable
            | ErrorKind::NotConnected
            | ErrorKind::UnexpectedEof
    )
}

/// Whether `error` is an HTTP/3 error caused by the server or the network.
#[cfg(feature = "http3")]
fn is_http3_connection_lost(error: &(dyn Error + 'static)) -> bool {
    use h3::error::{ConnectionError, StreamError};
    // The variants are non-exhaustive, which rules out tuple patterns.
    match error.downcast_ref::<StreamError>() {
        Some(StreamError::RemoteTerminate { .. } | StreamError::RemoteClosing { .. }) => true,
        Some(StreamError::ConnectionError { 0: error, .. }) => matches!(
            error,
            ConnectionError::Remote { .. } | ConnectionError::Timeout { .. }
        ),
        _ => false,
    }
}

/// There are no HTTP/3 errors without HTTP/3.
#[cfg(not(feature = "http3"))]
fn is_http3_connection_lost(_error: &(dyn Error + 'static)) -> bool {
    false
}

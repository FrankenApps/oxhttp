//! The read timeout of response bodies.
use futures_util::{stream, StreamExt};
use reqwest::{Body, Response, ResponseBuilderExt};
use std::error::Error;
use std::io;
use std::time::Duration;

/// Returns `response` with a body that fails with a timeout error once waiting for its next
/// part takes longer than `timeout`. The time between reads does not count.
pub(crate) fn with_read_timeout(mut response: Response, timeout: Duration) -> Response {
    let mut head = http::Response::builder()
        .url(response.url().clone())
        .status(response.status())
        .version(response.version());
    if let Some(headers) = head.headers_mut() {
        *headers = std::mem::take(response.headers_mut());
    }
    if let Some(extensions) = head.extensions_mut() {
        // Contains the remote address.
        extensions.extend(std::mem::take(response.extensions_mut()));
    }

    let body = stream::try_unfold(
        Box::pin(response.bytes_stream()),
        move |mut body| async move {
            match tokio::time::timeout(timeout, body.next()).await {
                Ok(Some(chunk)) => Ok(Some((chunk?, body))),
                Ok(None) => Ok(None),
                Err(_) => Err(Box::<dyn Error + Send + Sync>::from(io::Error::from(
                    io::ErrorKind::TimedOut,
                ))),
            }
        },
    );
    head.body(Body::wrap_stream(body))
        .expect("the parts of a response are valid")
        .into()
}

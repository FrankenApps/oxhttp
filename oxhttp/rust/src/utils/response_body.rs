//! Checks of response bodies that reqwest does not offer, and the joining of their chunks.
use futures_util::{stream, FutureExt, Stream, StreamExt};
use hyper::body::Bytes;
use reqwest::header::CONTENT_LENGTH;
use reqwest::{Body, Response, ResponseBuilderExt};
use std::error::Error;
use std::fmt::{self, Display};
use std::io;
use std::pin::Pin;
use std::time::Duration;

/// The error of a response body that ended before, or exceeded, its announced length.
#[derive(Debug)]
pub(crate) struct WrongLength {
    /// The number of bytes received.
    #[allow(dead_code, reason = "read by `Debug`")]
    received: u64,
    /// The number of bytes announced.
    #[allow(dead_code, reason = "read by `Debug`")]
    announced: u64,
}

impl Display for WrongLength {
    /// Writes the `Debug` form, which contains both lengths.
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{self:?}")
    }
}

impl Error for WrongLength {}

/// The chunks of a response body.
type Chunks = Pin<Box<dyn Stream<Item = reqwest::Result<Bytes>> + Send>>;

/// Returns `response` with a body that fails with a timeout error once waiting for its next
/// part takes longer than `timeout`. The time between reads does not count.
pub(crate) fn with_read_timeout(response: Response, timeout: Duration) -> Response {
    replace_body(response, |body| {
        stream::try_unfold(body, move |mut body| async move {
            match tokio::time::timeout(timeout, body.next()).await {
                Ok(Some(chunk)) => Ok(Some((chunk?, body))),
                Ok(None) => Ok(None),
                Err(_) => Err(Box::<dyn Error + Send + Sync>::from(io::Error::from(
                    io::ErrorKind::TimedOut,
                ))),
            }
        })
    })
}

/// Returns `response` with a body that fails with `WrongLength` unless it is as long as its
/// `Content-Length` header, if there is one.
///
/// Must not be used if there is no body despite the header, as in response to `HEAD`.
pub(crate) fn with_checked_length(response: Response) -> Response {
    let Some(announced) = response
        .headers()
        .get(CONTENT_LENGTH)
        .and_then(|length| length.to_str().ok()?.parse::<u64>().ok())
    else {
        return response;
    };
    replace_body(response, |body| {
        stream::try_unfold((body, 0), move |(mut body, received)| async move {
            let chunk = body.next().await.transpose()?;
            let received = received + chunk.as_ref().map_or(0, |chunk| chunk.len() as u64);
            if received > announced || (chunk.is_none() && received < announced) {
                return Err(Box::<dyn Error + Send + Sync>::from(WrongLength {
                    received,
                    announced,
                }));
            }
            Ok(chunk.map(|chunk| (chunk, (body, received))))
        })
    })
}

/// Joins chunks that have already arrived until they have `limit` bytes. Never waits for a
/// chunk to join it, and passes on a failure after the bytes before it.
// HTTP/3 yields one chunk per packet, and passing each to Dart costs more than copying it.
pub(crate) fn join_ready_chunks<E>(
    chunks: impl Stream<Item = Result<Bytes, E>> + Unpin,
    limit: usize,
) -> impl Stream<Item = Result<Vec<u8>, E>> {
    stream::unfold(
        (chunks.fuse(), None),
        move |(mut chunks, failure)| async move {
            if let Some(e) = failure {
                return Some((Err(e), (chunks, None)));
            }
            let mut joined = match chunks.next().await? {
                Ok(chunk) => Vec::from(chunk),
                Err(e) => return Some((Err(e), (chunks, None))),
            };
            let mut failure = None;
            while joined.len() < limit {
                match chunks.next().now_or_never() {
                    Some(Some(Ok(chunk))) => joined.extend_from_slice(&chunk),
                    Some(Some(Err(e))) => {
                        failure = Some(e);
                        break;
                    }
                    Some(None) | None => break,
                }
            }
            Some((Ok(joined), (chunks, failure)))
        },
    )
}

/// Returns `response` with its body replaced by `wrap`.
fn replace_body<S>(mut response: Response, wrap: impl FnOnce(Chunks) -> S) -> Response
where
    S: Stream<Item = Result<Bytes, Box<dyn Error + Send + Sync>>> + Send + 'static,
{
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

    let body = wrap(Box::pin(response.bytes_stream()));
    head.body(Body::wrap_stream(body))
        .expect("the parts of a response are valid")
        .into()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::utils::connection_error::{cause, is_connection_lost};
    use flutter_rust_bridge::for_generated::futures::channel::mpsc;
    use std::pin::pin;

    /// Returns a response announcing `length` bytes whose body is `chunks`.
    fn response(length: &str, chunks: &[&'static str]) -> Response {
        let chunks: Vec<_> = chunks.iter().map(|&chunk| io::Result::Ok(chunk)).collect();
        http::Response::builder()
            .header(CONTENT_LENGTH, length)
            .body(Body::wrap_stream(stream::iter(chunks)))
            .unwrap()
            .into()
    }

    #[tokio::test]
    async fn accepts_a_body_of_the_announced_length() {
        for (length, chunks) in [("7", &["con", "tent"][..]), ("0", &[]), ("invalid", &["a"])] {
            let response = with_checked_length(response(length, chunks));
            assert_eq!(response.headers()[CONTENT_LENGTH], length);
            assert_eq!(response.text().await.unwrap(), chunks.concat());
        }
    }

    #[tokio::test]
    async fn rejects_a_body_of_another_length() {
        for (length, received) in [("8", 7), ("6", 7), ("2", 3)] {
            let response = with_checked_length(response(length, &["con", "tent"]));
            let response = with_read_timeout(response, Duration::from_secs(60));
            let error = response.text().await.unwrap_err();
            assert!(is_connection_lost(&error));
            assert_eq!(
                cause(&error),
                format!("WrongLength {{ received: {received}, announced: {length} }}")
            );
        }
    }

    #[tokio::test]
    async fn joins_only_chunks_that_have_arrived() {
        let (sender, receiver) = mpsc::unbounded();
        let send = |chunk: Result<&'static str, &'static str>| {
            sender.unbounded_send(chunk.map(Bytes::from)).unwrap();
        };
        let mut joined = pin!(join_ready_chunks(receiver, 4));

        for chunk in ["a", "b", "cde", "f"] {
            send(Ok(chunk));
        }
        assert_eq!(joined.next().await.unwrap().unwrap(), b"abcde");
        assert_eq!(joined.next().await.unwrap().unwrap(), b"f");
        assert!(joined.next().now_or_never().is_none());

        // The bytes before a failure are not lost.
        send(Ok("g"));
        send(Err("failed"));
        assert_eq!(joined.next().await.unwrap().unwrap(), b"g");
        assert_eq!(joined.next().await.unwrap().unwrap_err(), "failed");

        send(Ok("h"));
        drop(sender);
        assert_eq!(joined.next().await.unwrap().unwrap(), b"h");
        assert!(joined.next().await.is_none());
    }
}

//! Streams of bytes from Dart to Rust, used for streamed request bodies.
use crate::api::error::OxHttpError;
use crate::api::native_buffer::{self, NativeBuffer};
use crate::frb_generated::RustAutoOpaque;
use flutter_rust_bridge::for_generated::futures::channel::mpsc;
use futures_util::{future, stream, SinkExt, Stream, StreamExt};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

/// The Dart-facing end of a byte stream.
pub struct Dart2RustStreamSink {
    /// Sends chunks, or the error that ends the stream, to the receiver.
    sender: mpsc::Sender<Result<Vec<u8>, OxHttpError>>,
    /// Whether Dart ended the stream with `close`.
    closed: Arc<AtomicBool>,
}

/// The Rust-facing end of a byte stream, passed to a request as its body.
pub struct Dart2RustStreamReceiver {
    /// Receives the chunks added by Dart, or the error that ends the stream.
    receiver: mpsc::Receiver<Result<Vec<u8>, OxHttpError>>,
    /// Whether Dart ended the stream with `close`.
    closed: Arc<AtomicBool>,
}

/// Creates a connected sink and receiver.
pub fn create_stream() -> (Dart2RustStreamSink, Dart2RustStreamReceiver) {
    // Dart already buffers; a buffer of 1 still measurably improves throughput.
    let (sender, receiver) = mpsc::channel(1);
    let closed = Arc::new(AtomicBool::new(false));
    (
        Dart2RustStreamSink {
            sender,
            closed: closed.clone(),
        },
        Dart2RustStreamReceiver { receiver, closed },
    )
}

impl Dart2RustStreamSink {
    /// Sends `data`, waiting while the receiver is not ready.
    pub async fn add(&mut self, data: RustAutoOpaque<NativeBuffer>) -> Result<(), OxHttpError> {
        self.sender
            .send(Ok(native_buffer::take(data)))
            .await
            .map_err(|_| OxHttpError::OxHttpUnknownError("Failed to send data".to_string()))
    }

    /// Fails the stream with `message`, which aborts the request instead of ending its body.
    pub async fn fail(&mut self, message: String) -> Result<(), OxHttpError> {
        self.sender
            .send(Err(OxHttpError::OxHttpUnknownError(message)))
            .await
            .map_err(|_| OxHttpError::OxHttpUnknownError("Failed to send error".to_string()))
    }

    /// Ends the stream.
    pub async fn close(&mut self) -> Result<(), OxHttpError> {
        self.closed.store(true, Ordering::Release);
        self.sender
            .close()
            .await
            .map_err(|_| OxHttpError::OxHttpUnknownError("Failed to close stream".to_string()))
    }
}

impl Dart2RustStreamReceiver {
    /// Returns the chunks, followed by an error if the sink was dropped without `close`,
    /// e.g. because its isolate exited: a truncated body must not look complete.
    pub(crate) fn into_stream(self) -> impl Stream<Item = Result<Vec<u8>, OxHttpError>> {
        let closed = self.closed;
        let end = stream::once(future::ready(())).filter_map(move |_| {
            let error = (!closed.load(Ordering::Acquire)).then(|| {
                Err(OxHttpError::OxHttpUnknownError(
                    "The body stream was dropped before its end".to_string(),
                ))
            });
            future::ready(error)
        });
        self.receiver.chain(end)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::native_buffer::create_native_buffer;

    /// Sends one chunk, ends the stream with or without `close` and returns its items.
    async fn send_chunk(close: bool) -> Vec<Result<Vec<u8>, OxHttpError>> {
        let (mut sink, receiver) = create_stream();
        let chunk = RustAutoOpaque::new(create_native_buffer(1).0);
        sink.add(chunk).await.unwrap();
        if close {
            sink.close().await.unwrap();
        }
        drop(sink);
        receiver.into_stream().collect().await
    }

    #[tokio::test]
    async fn ends_after_close() {
        let items = send_chunk(true).await;
        assert!(matches!(&items[..], [Ok(chunk)] if *chunk == [0]));
    }

    #[tokio::test]
    async fn fails_if_dropped_without_close() {
        let items = send_chunk(false).await;
        assert!(matches!(&items[..], [Ok(_), Err(_)]));
    }
}

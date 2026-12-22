//! Streams of bytes from Dart to Rust, used for streamed request bodies.
use crate::api::error::OxHttpError;
use flutter_rust_bridge::for_generated::futures::channel::mpsc;
use futures_util::SinkExt;

/// The Dart-facing end of a byte stream.
pub struct Dart2RustStreamSink {
    /// Sends chunks, or the error that ends the stream, to the receiver.
    sender: mpsc::Sender<Result<Vec<u8>, OxHttpError>>,
}

/// The Rust-facing end of a byte stream, passed to a request as its body.
pub struct Dart2RustStreamReceiver {
    /// Receives the chunks added by Dart, or the error that ends the stream.
    pub(crate) receiver: mpsc::Receiver<Result<Vec<u8>, OxHttpError>>,
}

/// Creates a connected sink and receiver.
pub fn create_stream() -> (Dart2RustStreamSink, Dart2RustStreamReceiver) {
    // Dart already buffers; a buffer of 1 still measurably improves throughput.
    let (sender, receiver) = mpsc::channel(1);
    (
        Dart2RustStreamSink { sender },
        Dart2RustStreamReceiver { receiver },
    )
}

impl Dart2RustStreamSink {
    /// Sends `data`, waiting while the receiver is not ready.
    pub async fn add(&mut self, data: Vec<u8>) -> Result<(), OxHttpError> {
        self.sender
            .send(Ok(data))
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
        self.sender
            .close()
            .await
            .map_err(|_| OxHttpError::OxHttpUnknownError("Failed to close stream".to_string()))
    }
}

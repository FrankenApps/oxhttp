//! Streams of bytes from Dart to Rust, used for streamed request bodies.
use crate::api::error::OxhttpError;
use flutter_rust_bridge::for_generated::futures::channel::mpsc;
use futures_util::SinkExt;

/// The Dart-facing end of a byte stream.
pub struct Dart2RustStreamSink {
    /// Sends chunks to the receiver.
    sender: mpsc::Sender<Vec<u8>>,
}

/// The Rust-facing end of a byte stream, passed to a request as its body.
pub struct Dart2RustStreamReceiver {
    /// Receives the chunks added by Dart.
    pub(crate) receiver: mpsc::Receiver<Vec<u8>>,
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
    pub async fn add(&mut self, data: Vec<u8>) -> Result<(), OxhttpError> {
        self.sender
            .send(data)
            .await
            .map_err(|_| OxhttpError::OxhttpUnknownError("Failed to send data".to_string()))
    }

    /// Ends the stream.
    pub async fn close(&mut self) -> Result<(), OxhttpError> {
        self.sender
            .close()
            .await
            .map_err(|_| OxhttpError::OxhttpUnknownError("Failed to close stream".to_string()))
    }
}

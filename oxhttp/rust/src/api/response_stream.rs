//! The link from the Dart listener of a streamed response body back to its request.
use flutter_rust_bridge::frb;
use tokio::sync::watch;
use tokio_util::sync::CancellationToken;

/// The number of bytes Dart may lag behind before the request stops reading the body.
// Large enough not to stall a fast connection while Dart is busy for a few frames.
const WINDOW: u64 = 4 * 1024 * 1024;

/// The Dart-facing end, kept by the response body; dropping it ends the request, either
/// because Dart cancelled the subscription or because the response was garbage collected.
#[frb(opaque)]
pub struct ResponseStreamHandle {
    /// Cancelled once nobody can receive the body anymore.
    released: CancellationToken,
    /// The number of bytes the listener has received.
    consumed: watch::Sender<u64>,
}

/// The Rust-facing end, passed to the request.
// Separate from the handle: frb keeps the arguments of a call alive until it returns, so
// the handle would not be garbage collected while the request runs.
#[frb(opaque)]
pub struct ResponseStreamMonitor {
    /// Cancelled once the handle is dropped.
    released: CancellationToken,
    /// The number of bytes the listener has received.
    consumed: watch::Receiver<u64>,
    /// The number of bytes sent to Dart.
    sent: u64,
}

impl Drop for ResponseStreamHandle {
    /// Ends the request.
    fn drop(&mut self) {
        self.released.cancel();
    }
}

/// Creates the connected handle and monitor of one response stream.
#[frb(sync)]
pub fn create_response_stream() -> (ResponseStreamHandle, ResponseStreamMonitor) {
    let released = CancellationToken::new();
    let (consumed, consumed_receiver) = watch::channel(0);
    (
        ResponseStreamHandle {
            released: released.clone(),
            consumed,
        },
        ResponseStreamMonitor {
            released,
            consumed: consumed_receiver,
            sent: 0,
        },
    )
}

/// Reports that the listener received `bytes` more bytes, so that as many can follow.
///
/// May be called for several chunks at once, but for less than `WINDOW` bytes.
#[frb(sync)]
pub fn response_stream_consumed(handle: &ResponseStreamHandle, bytes: u32) {
    handle
        .consumed
        .send_modify(|consumed| *consumed += u64::from(bytes));
}

impl ResponseStreamMonitor {
    /// Returns the token cancelled when Dart releases the handle.
    pub(crate) fn release_token(&self) -> CancellationToken {
        self.released.clone()
    }

    /// Records a chunk of `bytes` bytes sent to Dart.
    pub(crate) fn add_sent(&mut self, bytes: usize) {
        self.sent += bytes as u64;
    }

    /// Waits until Dart lags behind by less than `WINDOW` bytes.
    pub(crate) async fn ready(&mut self) {
        let sent = self.sent;
        // Fails only if the handle was released, which ends the request anyway.
        let _ = self
            .consumed
            .wait_for(|consumed| sent - *consumed < WINDOW)
            .await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::FutureExt;

    #[test]
    fn reports_when_dart_releases_the_handle() {
        let (handle, monitor) = create_response_stream();
        let released = monitor.release_token();
        assert!(!released.is_cancelled());
        drop(handle);
        assert!(released.is_cancelled());
    }

    #[test]
    fn waits_while_dart_lags_behind() {
        let (handle, mut monitor) = create_response_stream();
        monitor.add_sent(WINDOW as usize - 1);
        assert!(monitor.ready().now_or_never().is_some());
        monitor.add_sent(10);
        assert!(monitor.ready().now_or_never().is_none());
        response_stream_consumed(&handle, 9);
        assert!(monitor.ready().now_or_never().is_none());
        response_stream_consumed(&handle, 1);
        assert!(monitor.ready().now_or_never().is_some());
    }
}

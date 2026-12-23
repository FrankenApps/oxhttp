//! The link from the Dart listener of a streamed response body back to its request.
use flutter_rust_bridge::frb;
use tokio_util::sync::CancellationToken;

/// The Dart-facing end, kept by the response body; dropping it ends the request, either
/// because Dart cancelled the subscription or because the response was garbage collected.
#[frb(opaque)]
pub struct ResponseStreamHandle {
    /// Cancelled once nobody can receive the body anymore.
    released: CancellationToken,
}

/// The Rust-facing end, passed to the request.
// Separate from the handle: frb keeps the arguments of a call alive until it returns, so
// the handle would not be garbage collected while the request runs.
#[frb(opaque)]
pub struct ResponseStreamMonitor {
    /// Cancelled once the handle is dropped.
    released: CancellationToken,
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
    (
        ResponseStreamHandle {
            released: released.clone(),
        },
        ResponseStreamMonitor { released },
    )
}

impl ResponseStreamMonitor {
    /// Completes when Dart releases the handle.
    pub(crate) async fn released(&self) {
        self.released.cancelled().await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::FutureExt;

    #[test]
    fn reports_when_dart_releases_the_handle() {
        let (handle, monitor) = create_response_stream();
        assert!(monitor.released().now_or_never().is_none());
        drop(handle);
        assert!(monitor.released().now_or_never().is_some());
    }
}

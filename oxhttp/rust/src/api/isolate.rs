//! Ends the work of a Dart isolate when it exits, e.g. on a Flutter hot restart.
use flutter_rust_bridge::frb;
use tokio_util::sync::CancellationToken;

use crate::frb_generated::RustAutoOpaque;

/// Represents a Dart isolate, which keeps it until it exits; dropping it cancels the
/// requests started with it.
#[frb(opaque)]
pub struct IsolateHandle {
    /// Cancelled once the isolate has exited.
    exited: CancellationToken,
}

impl Drop for IsolateHandle {
    /// Cancels the requests of the isolate.
    fn drop(&mut self) {
        self.exited.cancel();
    }
}

/// Creates the handle of the calling isolate.
#[frb(sync)]
pub fn create_isolate_handle() -> IsolateHandle {
    IsolateHandle {
        exited: CancellationToken::new(),
    }
}

/// Returns the token cancelled when the isolate of `handle` exits, or one that is never
/// cancelled if `None`.
// Takes the handle by value: a request holding on to it would keep it from being dropped.
pub(crate) fn exit_token(handle: Option<RustAutoOpaque<IsolateHandle>>) -> CancellationToken {
    handle
        .map(|handle| handle.try_read().unwrap().exited.clone())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancels_when_the_isolate_drops_its_handle() {
        let handle = RustAutoOpaque::new(create_isolate_handle());
        let exited = exit_token(Some(handle.clone()));
        assert!(!exited.is_cancelled());
        drop(handle);
        assert!(exited.is_cancelled());
        assert!(!exit_token(None).is_cancelled());
    }
}

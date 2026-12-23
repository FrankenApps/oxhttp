//! The progress of a file transfer, which Dart polls.
use flutter_rust_bridge::frb;
use std::sync::{Arc, Mutex};

/// The progress of one direction of a request whose bytes do not pass through Dart.
// Polled by Dart: reporting every chunk would cost a message to its event loop each.
#[frb(opaque)]
#[derive(Clone)]
pub struct TransferProgress(Arc<Mutex<TransferState>>);

/// A snapshot of a `TransferProgress`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TransferState {
    /// The number of bytes transferred so far.
    pub count: i64,
    /// The number of bytes to transfer, or -1 while it is unknown.
    pub total: i64,
    /// Whether all bytes are transferred.
    pub done: bool,
}

/// Creates the progress of a transfer that has not started.
#[frb(sync)]
pub fn create_transfer_progress() -> TransferProgress {
    TransferProgress(Arc::new(Mutex::new(TransferState::started(None))))
}

/// Returns the current state of `progress`.
#[frb(sync)]
pub fn read_transfer_progress(progress: &TransferProgress) -> TransferState {
    *progress.0.lock().unwrap()
}

impl TransferState {
    /// Returns the state before the first of `total` bytes, if known, is transferred.
    fn started(total: Option<u64>) -> Self {
        Self {
            count: 0,
            total: total.map_or(-1, |total| total as i64),
            done: false,
        }
    }
}

impl TransferProgress {
    /// Starts at zero with the number of bytes to transfer, if known.
    pub(crate) fn start(&self, total: Option<u64>) {
        *self.0.lock().unwrap() = TransferState::started(total);
    }

    /// Adds `bytes` transferred bytes.
    pub(crate) fn add(&self, bytes: usize) {
        self.0.lock().unwrap().count += bytes as i64;
    }

    /// Marks the transfer as complete, whose length is known by now.
    pub(crate) fn finish(&self) {
        let mut state = self.0.lock().unwrap();
        state.total = state.count;
        state.done = true;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn learns_an_unknown_total_when_it_finishes() {
        let progress = create_transfer_progress();
        progress.add(3);
        progress.add(4);
        let state = |count, total, done| TransferState { count, total, done };
        assert_eq!(read_transfer_progress(&progress), state(7, -1, false));
        progress.finish();
        assert_eq!(read_transfer_progress(&progress), state(7, 7, true));
        progress.start(Some(9));
        assert_eq!(read_transfer_progress(&progress), state(0, 9, false));
    }
}

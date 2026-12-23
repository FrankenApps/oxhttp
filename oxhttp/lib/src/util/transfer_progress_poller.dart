import 'dart:async';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/request.dart';
import 'package:oxhttp/src/rust/api/progress.dart' as rust;

/// The time between two notifications (50 per second).
const _interval = Duration(milliseconds: 20);

/// Reports the progress of a transfer whose bytes do not pass through Dart, by reading
/// it from Rust at regular intervals between [start] and [complete] or [stop].
@internal
class TransferProgressPoller {
  /// The callback receiving the progress.
  final ProgressCallback onProgress;

  /// The progress, updated by Rust.
  final rust.TransferProgress progress = rust.createTransferProgress();

  /// The state last seen.
  rust.TransferState? _last;

  /// Fires until the transfer is done.
  Timer? _timer;

  /// Creates a poller reporting to [onProgress].
  TransferProgressPoller(this.onProgress);

  /// Starts reporting.
  void start() => _timer = Timer.periodic(_interval, (_) => _poll());

  /// Reports the progress if bytes were transferred since the last call or if the
  /// transfer is done.
  void _poll() {
    final state = rust.readTransferProgress(progress: progress);
    if (state == _last) {
      return;
    }
    _last = state;
    if (state.done) {
      stop();
    }
    if (state.done || state.count > 0) {
      onProgress(state.count, state.total);
    }
  }

  /// Reports the final progress and stops.
  void complete() {
    stop();
    _poll();
  }

  /// Stops without another report.
  void stop() => _timer?.cancel();
}

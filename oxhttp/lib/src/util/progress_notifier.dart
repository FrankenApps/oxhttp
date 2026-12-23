import 'package:meta/meta.dart';
import 'package:oxhttp/src/model/request.dart';

/// The minimum time between two notifications in milliseconds (50 per second).
const _minNotifyInterval = 20;

/// A notifier for progress with rate limiting.
@internal
class ProgressNotifier {
  /// The callback receiving the progress.
  final ProgressCallback onProgress;

  /// When [onProgress] was last called, in milliseconds since the epoch.
  int lastNotify = 0;

  /// The number of bytes transferred so far.
  int bytes = 0;

  /// Creates a notifier reporting to [onProgress].
  ProgressNotifier(this.onProgress);

  /// Adds [newBytes] and notifies unless the last notification is too recent.
  void notify(int newBytes, int total) {
    bytes += newBytes;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastNotify >= _minNotifyInterval) {
      lastNotify = now;
      onProgress(bytes, total);
    }
  }

  /// Reports that all bytes are transferred, whose number is known by now.
  void notifyDone() {
    onProgress(bytes, bytes);
  }
}

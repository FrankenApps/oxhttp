import 'dart:async';
import 'dart:typed_data';

/// Collects the bytes of a stream, e.g. a body for DevTools.
class ByteStreamSubscription {
  /// The bytes added so far.
  final _bytesBuilder = BytesBuilder(copy: false);

  /// Completes on [close].
  final _completer = Completer<void>();

  /// Adds [bytes].
  void addBytes(Uint8List bytes) {
    _bytesBuilder.add(bytes);
  }

  /// Marks the bytes as complete.
  void close() {
    _completer.complete();
  }

  /// Returns a future that completes
  /// when all bytes have been added to the stream.
  Future<Uint8List> waitForBytes() async {
    await _completer.future;
    return _bytesBuilder.takeBytes();
  }
}

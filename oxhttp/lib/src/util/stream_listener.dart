import 'dart:typed_data';

/// The number of bytes collected before passing them on (1 MiB).
const _bufferSize = 1024 * 1024;

/// Passes the chunks of [stream] to [onData] in batches of about [_bufferSize]
/// bytes, pausing the stream while [onData] runs, then calls [onDone].
Future<void> listenToStreamWithBackpressure({
  required Stream<List<int>> stream,
  required Future<void> Function(Uint8List) onData,
  required Future<void> Function() onDone,
}) async {
  final bytesBuilder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    bytesBuilder.add(chunk);

    if (bytesBuilder.length > _bufferSize) {
      await onData(bytesBuilder.takeBytes());
    }
  }

  if (bytesBuilder.isNotEmpty) {
    await onData(bytesBuilder.takeBytes());
  }

  await onDone();
}

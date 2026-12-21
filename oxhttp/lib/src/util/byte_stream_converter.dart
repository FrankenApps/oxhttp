import 'dart:typed_data';

/// Conversion of bytes to a stream.
extension Uint8ListExt on Uint8List {
  /// Yields views of [chunkSize] bytes without copying.
  Stream<Uint8List> toStream({required int chunkSize}) async* {
    final byteArray = this;

    int offset = 0;
    while (offset < byteArray.length) {
      int end = offset + chunkSize;
      if (end > byteArray.length) end = byteArray.length;

      var chunk = Uint8List.sublistView(byteArray, offset, end);
      yield chunk;

      offset = end;
    }
  }
}

/// Collection of a byte stream.
extension ByteStreamExt on Stream<List<int>> {
  /// Concatenates all chunks.
  Future<Uint8List> toUint8List() async {
    final bytesBuilder = BytesBuilder(copy: false);
    await for (final chunk in this) {
      bytesBuilder.add(chunk);
    }

    return bytesBuilder.takeBytes();
  }
}

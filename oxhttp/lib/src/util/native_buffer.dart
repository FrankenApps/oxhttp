import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:oxhttp/src/rust/api/native_buffer.dart' as rust;

/// The size above which bytes are passed to Rust in a [rust.NativeBuffer]. Smaller ones
/// are at least as fast as an argument.
@internal
const largeSize = 64 * 1024;

/// Copies [bytes] at once into memory of Rust.
@internal
rust.NativeBuffer toNativeBuffer(Uint8List bytes) {
  final (buffer, address) = rust.createNativeBuffer(length: bytes.length);
  Pointer<Uint8>.fromAddress(address)
      .asTypedList(bytes.length)
      .setAll(0, bytes);
  return buffer;
}

/// Copies [text] as UTF-8 into memory of Rust.
@internal
rust.NativeBuffer textToNativeBuffer(String text) =>
    toNativeBuffer(utf8.encode(text));

import 'dart:io';

import 'package:meta/meta.dart';

/// The headers of an [HttpClientRequest] or [HttpClientResponse].
///
/// Names are case-insensitive. They are sent in lowercase unless added with
/// `preserveHeaderCase`.
@internal
class OxHttpIoHeaders implements HttpHeaders {
  /// The header values by lowercase name.
  final Map<String, List<String>> _values = {};

  /// The name to send for each lowercase name.
  final Map<String, String> _names = {};

  /// Creates empty headers.
  OxHttpIoHeaders();

  /// Creates the headers of a response from its name-value pairs.
  OxHttpIoHeaders.fromList(List<(String, String)> headers) {
    for (final (name, value) in headers) {
      add(name, value);
    }
    contentLength =
        int.tryParse(value(HttpHeaders.contentLengthHeader) ?? '') ?? -1;
    final type = value(HttpHeaders.contentTypeHeader);
    if (type != null) {
      contentType = ContentType.parse(type);
    }
  }

  /// The headers as name-value pairs, with the names as they are sent.
  Iterable<(String, String)> get entries sync* {
    for (final entry in _values.entries) {
      for (final value in entry.value) {
        yield (_names[entry.key]!, value);
      }
    }
  }

  /// Ignored: the transfer encoding is chosen by the Rust client.
  @override
  bool chunkedTransferEncoding = false;

  @override
  int contentLength = -1;

  @override
  ContentType? contentType;

  @override
  DateTime? date;

  @override
  DateTime? expires;

  @override
  String? host;

  @override
  DateTime? ifModifiedSince;

  @override
  bool persistentConnection = true;

  @override
  int? port;

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    _values.putIfAbsent(key, () => []).add(value.toString());
    if (preserveHeaderCase || !_names.containsKey(key)) {
      _names[key] = preserveHeaderCase ? name : key;
    }
  }

  @override
  void clear() {
    _values.clear();
    _names.clear();
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach((key, values) => action(_names[key]!, values));
  }

  /// Not supported; throws an [UnimplementedError].
  @override
  void noFolding(String name) =>
      throw UnimplementedError("noFolding is not supported");

  @override
  void remove(String name, Object value) {
    final key = name.toLowerCase();
    final values = _values[key];
    values?.remove(value.toString());
    if (values?.isEmpty ?? false) {
      removeAll(key);
    }
  }

  @override
  void removeAll(String name) {
    final key = name.toLowerCase();
    _values.remove(key);
    _names.remove(key);
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    _values[key] = [value.toString()];
    _names[key] = preserveHeaderCase ? name : key;
  }

  @override
  String? value(String name) {
    return _values[name.toLowerCase()]?.firstOrNull;
  }
}

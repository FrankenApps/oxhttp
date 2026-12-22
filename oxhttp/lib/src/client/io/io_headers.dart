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
  int get contentLength =>
      int.tryParse(value(HttpHeaders.contentLengthHeader) ?? '') ?? -1;

  @override
  set contentLength(int length) =>
      _setOrRemove(HttpHeaders.contentLengthHeader, length < 0 ? null : length);

  @override
  ContentType? get contentType =>
      switch (value(HttpHeaders.contentTypeHeader)) {
        final type? => ContentType.parse(type),
        null => null,
      };

  @override
  set contentType(ContentType? type) =>
      _setOrRemove(HttpHeaders.contentTypeHeader, type);

  @override
  DateTime? get date => _dateValue(HttpHeaders.dateHeader);

  @override
  set date(DateTime? date) => _setOrRemove(HttpHeaders.dateHeader, date);

  @override
  DateTime? get expires => _dateValue(HttpHeaders.expiresHeader);

  @override
  set expires(DateTime? expires) =>
      _setOrRemove(HttpHeaders.expiresHeader, expires);

  @override
  DateTime? get ifModifiedSince =>
      _dateValue(HttpHeaders.ifModifiedSinceHeader);

  @override
  set ifModifiedSince(DateTime? date) =>
      _setOrRemove(HttpHeaders.ifModifiedSinceHeader, date);

  @override
  String? get host => _host;

  /// Backing field of [host].
  String? _host;

  /// Overrides the host of the URL in the `host` header, together with [port].
  @override
  set host(String? host) {
    _host = host;
    _updateHost();
  }

  @override
  int? get port => _port;

  /// Backing field of [port].
  int? _port;

  /// The port in the `host` header; ignored without a [host].
  @override
  set port(int? port) {
    _port = port;
    _updateHost();
  }

  /// Ignored: connections are pooled by the Rust client.
  @override
  bool persistentConnection = true;

  /// Sets the `host` header from [host] and [port].
  void _updateHost() => _setOrRemove(
    HttpHeaders.hostHeader,
    _host == null || _port == null ? _host : '$_host:$_port',
  );

  /// Sets the header [name] to [value], or removes it if [value] is null.
  void _setOrRemove(String name, Object? value) =>
      value == null ? removeAll(name) : set(name, value);

  /// Returns the date in the header [name], or null if missing or invalid.
  DateTime? _dateValue(String name) {
    final date = value(name);
    if (date == null) return null;
    try {
      return HttpDate.parse(date);
    } on HttpException {
      return null;
    }
  }

  /// Returns the header values for [value]: one per element of an [Iterable],
  /// with dates in the HTTP format.
  static List<String> _format(Object value) => switch (value) {
    Iterable<Object?>() => [
      for (final element in value) ..._format(element ?? ''),
    ],
    DateTime() => [HttpDate.format(value)],
    _ => [value.toString()],
  };

  @override
  List<String>? operator [](String name) => _values[name.toLowerCase()];

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    _values.putIfAbsent(key, () => []).addAll(_format(value));
    if (preserveHeaderCase || !_names.containsKey(key)) {
      _names[key] = preserveHeaderCase ? name : key;
    }
  }

  @override
  void clear() {
    _host = null;
    _port = null;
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
    _format(value).forEach((element) => values?.remove(element));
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
    _values[key] = _format(value);
    _names[key] = preserveHeaderCase ? name : key;
  }

  @override
  String? value(String name) {
    return _values[name.toLowerCase()]?.firstOrNull;
  }
}

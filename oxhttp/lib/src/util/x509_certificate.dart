import 'dart:convert';
import 'dart:io' show X509Certificate;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';

/// An [X509Certificate] backed by its DER encoding, because those of `dart:io` cannot
/// be created.
///
/// Its fields are parsed on access and throw a [FormatException] if the certificate is
/// malformed, which is only possible if certificates are not verified.
@internal
class DerCertificate implements X509Certificate {
  @override
  final Uint8List der;

  /// Creates a certificate from its [der] encoding.
  DerCertificate(this.der);

  /// The fields up to the subject.
  late final _fields = _CertificateFields.parse(der);

  @override
  late final String pem = _encodePem();

  @override
  late final Uint8List sha1 = Uint8List.fromList(
    crypto.sha1.convert(der).bytes,
  );

  @override
  String get subject => _fields.subject;

  @override
  String get issuer => _fields.issuer;

  @override
  DateTime get startValidity => _fields.startValidity;

  @override
  DateTime get endValidity => _fields.endValidity;

  /// Returns [der] in the PEM format, with 64 characters per line.
  String _encodePem() {
    final body = base64.encode(der);
    final pem = StringBuffer('-----BEGIN CERTIFICATE-----\n');
    for (var i = 0; i < body.length; i += 64) {
      pem.writeln(body.substring(i, (i + 64).clamp(0, body.length)));
    }
    pem.write('-----END CERTIFICATE-----\n');
    return pem.toString();
  }
}

/// The parsed fields of a certificate.
class _CertificateFields {
  /// The name of the owner, e.g. `/C=AT/CN=example.com`.
  final String subject;

  /// The name of the certificate authority, in the format of [subject].
  final String issuer;

  /// The time from which the certificate is valid.
  final DateTime startValidity;

  /// The time until which the certificate is valid.
  final DateTime endValidity;

  _CertificateFields({
    required this.subject,
    required this.issuer,
    required this.startValidity,
    required this.endValidity,
  });

  /// Parses the certificate [der]; throws a [FormatException] if it is malformed.
  factory _CertificateFields.parse(Uint8List der) {
    // RFC 5280, section 4.1.
    final certificate = _DerReader(der).read(_sequence);
    final fields = _DerReader(certificate).reader(_sequence);
    if (fields.nextTag == _explicitVersion) {
      fields.read(_explicitVersion);
    }
    fields.read(_integer); // Serial number
    fields.read(_sequence); // Signature algorithm
    final issuer = _parseName(fields.reader(_sequence));
    final validity = fields.reader(_sequence);
    return _CertificateFields(
      issuer: issuer,
      startValidity: _parseTime(validity),
      endValidity: _parseTime(validity),
      subject: _parseName(fields.reader(_sequence)),
    );
  }
}

const _integer = 0x02;
const _objectIdentifier = 0x06;
const _teletexString = 0x14;
const _utcTime = 0x17;
const _generalizedTime = 0x18;
const _bmpString = 0x1e;
const _sequence = 0x30;
const _set = 0x31;
const _explicitVersion = 0xa0;

/// The short names of the attributes of a name, as OpenSSL and `dart:io` print them.
const _attributeNames = {
  '2.5.4.3': 'CN',
  '2.5.4.4': 'SN',
  '2.5.4.5': 'serialNumber',
  '2.5.4.6': 'C',
  '2.5.4.7': 'L',
  '2.5.4.8': 'ST',
  '2.5.4.9': 'street',
  '2.5.4.10': 'O',
  '2.5.4.11': 'OU',
  '2.5.4.12': 'title',
  '2.5.4.13': 'description',
  '2.5.4.15': 'businessCategory',
  '2.5.4.17': 'postalCode',
  '2.5.4.42': 'GN',
  '2.5.4.43': 'initials',
  '2.5.4.46': 'dnQualifier',
  '1.2.840.113549.1.9.1': 'emailAddress',
  '0.9.2342.19200300.100.1.1': 'UID',
  '0.9.2342.19200300.100.1.25': 'DC',
};

/// Formats the attributes of [name] like OpenSSL, e.g. `/C=AT/CN=example.com`.
String _parseName(_DerReader name) {
  final result = StringBuffer();
  while (name.nextTag != null) {
    final attributes = name.reader(_set);
    while (attributes.nextTag != null) {
      final attribute = attributes.reader(_sequence);
      final type = _parseObjectIdentifier(attribute.read(_objectIdentifier));
      final value = _parseString(attribute);
      result.write('/${_attributeNames[type] ?? type}=$value');
    }
  }
  return result.toString();
}

/// Returns the dotted form of an object identifier, e.g. `2.5.4.3`.
String _parseObjectIdentifier(Uint8List bytes) {
  final parts = <int>[];
  var part = 0;
  for (final byte in bytes) {
    part = part << 7 | byte & 0x7f;
    if (byte & 0x80 != 0) continue;
    if (parts.isEmpty) {
      // The first number encodes the first two parts.
      final first = part < 80 ? part ~/ 40 : 2;
      parts.addAll([first, part - first * 40]);
    } else {
      parts.add(part);
    }
    part = 0;
  }
  return parts.join('.');
}

/// Reads a string in any of the encodings allowed in names.
String _parseString(_DerReader reader) {
  final tag = reader.nextTag;
  final bytes = reader.read(tag);
  return switch (tag) {
    _teletexString => latin1.decode(bytes),
    _bmpString => String.fromCharCodes([
      for (var i = 0; i + 1 < bytes.length; i += 2)
        bytes[i] << 8 | bytes[i + 1],
    ]),
    // The others are UTF-8 or subsets of it.
    _ => utf8.decode(bytes, allowMalformed: true),
  };
}

/// The two time formats, whose years have two or four digits.
final _timeFormat = RegExp(r'^(\d{2}|\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$');

/// Reads a time, which is always in UTC.
DateTime _parseTime(_DerReader reader) {
  final tag = reader.nextTag == _generalizedTime ? _generalizedTime : _utcTime;
  final text = latin1.decode(reader.read(tag));
  final match = _timeFormat.firstMatch(text);
  if (match == null || match[1]!.length != (tag == _utcTime ? 2 : 4)) {
    throw FormatException('Invalid time in a certificate', text);
  }
  final [year, month, day, hour, minute, second] = [
    for (var i = 1; i <= 6; i++) int.parse(match[i]!),
  ];
  final century = switch (tag) {
    _utcTime => year < 50 ? 2000 : 1900,
    _ => 0,
  };
  return DateTime.utc(century + year, month, day, hour, minute, second);
}

/// Reads consecutive DER elements.
class _DerReader {
  /// The encoded elements.
  final Uint8List _bytes;

  /// The position of the next element.
  int _offset = 0;

  /// Creates a reader of the elements in [_bytes].
  _DerReader(this._bytes);

  /// The tag of the next element, or null at the end.
  int? get nextTag => _offset < _bytes.length ? _bytes[_offset] : null;

  /// Returns a reader of the content of the next element, see [read].
  _DerReader reader(int tag) => _DerReader(read(tag));

  /// Returns the content of the next element and moves past it. Throws a
  /// [FormatException] unless it is complete and has the given [tag].
  Uint8List read(int? tag) {
    if (tag == null || nextTag != tag) {
      throw FormatException('Unexpected element in a certificate', nextTag);
    }
    _offset++;
    var length = _readByte();
    if (length >= 0x80) {
      final lengthBytes = length & 0x7f;
      if (lengthBytes > 4) {
        throw const FormatException('Too long element in a certificate');
      }
      length = 0;
      for (var i = 0; i < lengthBytes; i++) {
        length = length << 8 | _readByte();
      }
    }
    final start = _offset;
    if (length > _bytes.length - start) {
      throw const FormatException('Truncated certificate');
    }
    _offset += length;
    return Uint8List.sublistView(_bytes, start, _offset);
  }

  /// Returns the next byte.
  int _readByte() {
    if (_offset >= _bytes.length) {
      throw const FormatException('Truncated certificate');
    }
    return _bytes[_offset++];
  }
}

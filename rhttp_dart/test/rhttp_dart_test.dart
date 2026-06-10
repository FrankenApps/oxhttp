import 'package:rhttp_dart/src/util/collection.dart';
import 'package:rhttp_dart/src/util/strings.dart';
import 'package:test/test.dart';

void main() {
  test('Should parse a valid integer', () {
    expect('42'.toInt(), 42);
  });

  test('Should return null for an invalid integer', () {
    expect('abc'.toInt(), isNull);
  });

  test('Should return the first matching element', () {
    expect([1, 2, 3].firstWhereOrNull((e) => e > 1), 2);
  });

  test('Should return null when no element matches', () {
    expect([1, 2, 3].firstWhereOrNull((e) => e > 3), isNull);
  });
}

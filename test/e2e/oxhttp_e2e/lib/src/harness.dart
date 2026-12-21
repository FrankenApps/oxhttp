/// The functions of a test framework that the suite declares its tests with.
///
/// `package:test` and `flutter_test` declare tests in different ways, so the
/// suite cannot import either; each runner passes its own functions instead.
/// Assertions use `package:matcher`, which works under both.
class TestHarness {
  /// Declares a group of tests.
  final void Function(String description, void Function() body) group;

  /// Declares a test.
  final void Function(String description, dynamic Function() body) test;

  /// Runs [body] once before the tests of the enclosing group.
  final void Function(dynamic Function() body) setUpAll;

  /// Runs [body] once after the tests of the enclosing group.
  final void Function(dynamic Function() body) tearDownAll;

  /// Runs [callback] after the current test.
  final void Function(dynamic Function() callback) addTearDown;

  /// Creates a harness from the functions of a test framework.
  const TestHarness({
    required this.group,
    required this.test,
    required this.setUpAll,
    required this.tearDownAll,
    required this.addTearDown,
  });
}

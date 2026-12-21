import 'package:meta/meta.dart';

/// Collection helpers.
@internal
extension IterableExt<T> on Iterable<T> {
  /// Returns the first element satisfying [test], or null.
  T? firstWhereOrNull(bool Function(T) test) {
    for (final element in this) {
      if (test(element)) {
        return element;
      }
    }
    return null;
  }
}

/// String helpers.
extension StringExt on String {
  /// Parses the string as an integer, or returns null.
  int? toInt() {
    return int.tryParse(this);
  }
}

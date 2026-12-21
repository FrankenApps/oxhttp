/// Conversions of header name-value pairs.
extension HttpHeaderListExt on List<(String, String)> {
  /// The headers as a map; the last value of a repeated name wins.
  Map<String, String> get asHeaderMap => {
    for (final entry in this) entry.$1: entry.$2,
  };

  /// The headers as a map with all values of each name.
  Map<String, List<String>> get asHeaderMapList => () {
    final map = <String, List<String>>{};
    for (final entry in this) {
      map.putIfAbsent(entry.$1, () => []).add(entry.$2);
    }
    return map;
  }();
}

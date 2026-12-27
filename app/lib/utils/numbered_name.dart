/// The names a clash falls back to, shared by every place that picks a free folder name: an import's Keep both, an
/// install's second file of one mod, first run's bring in and its suggested library folder.
library;

/// `base (2)`, `base (3)` and on, in the order they are tried. Endless: take what you need.
Iterable<String> numberedNames(String base) sync* {
  for (var n = 2;; n++) {
    yield '$base ($n)';
  }
}

/// [base] unless [tryBase] is false, then [numberedNames], the first that [taken] doesn't refuse. Null when the first
/// [limit] numbers are all taken; with no [limit] it never is.
Future<String?> firstFreeName(
  String base,
  Future<bool> Function(String name) taken, {
  bool tryBase = true,
  int? limit,
}) async {
  if (tryBase && !await taken(base)) return base;
  final names = limit == null ? numberedNames(base) : numberedNames(base).take(limit);
  for (final name in names) {
    if (!await taken(name)) return name;
  }
  return null;
}

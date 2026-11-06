/// The top-level fields of a pubspec a tool reads without a YAML parser.
/// Pure Dart: it reads text, so it works on every platform.
library;

/// Reads a pubspec's own top-level `name:` and `version:`.
abstract final class PubspecFields {
  /// The `name:` of the pubspec [text], or null when it has none.
  static String? name(String text) => _field(text, 'name');

  /// The `version:` of the pubspec [text], or null when it has none.
  /// Quotes around it are taken off: `version: '1.2.3'` is `1.2.3`.
  static String? version(String text) => _field(text, 'version');

  /// The plain value of the top-level [key] in [text]: written on its own
  /// line, at the start of it, with any comment after it left out.
  static String? _field(String text, String key) {
    final value = RegExp(
      '^${RegExp.escape(key)}:[ \\t]*([^\\s#]+)',
      multiLine: true,
    ).firstMatch(text)?.group(1);
    if (value == null) return null;
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      final inner = value.substring(1, value.length - 1);
      return inner.isEmpty ? null : inner;
    }
    return value;
  }
}

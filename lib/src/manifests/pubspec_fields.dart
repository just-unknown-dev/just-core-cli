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

  /// The Flutter version a `just` plugin pins the projects of its kind to,
  /// from its pubspec [text], or null when it pins none:
  ///
  /// ```yaml
  /// just:
  ///   flutter: 3.47.9
  /// ```
  ///
  /// The key sits in the plugin's own pubspec, which pub.dev serves as it
  /// is, so `just create` can read it before the plugin is fetched.
  static String? flutterPin(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    final start = lines.indexWhere(
      (l) => RegExp(r'^just:[ \t]*(#.*)?$').hasMatch(l),
    );
    if (start < 0) return null;
    for (final line in lines.skip(start + 1)) {
      if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
      // The block ends at the next top-level key.
      if (!line.startsWith(' ') && !line.startsWith('\t')) return null;
      final value = RegExp(
        r'^[ \t]+flutter:[ \t]*([^\s#]+)',
      ).firstMatch(line)?.group(1);
      if (value != null) return _unquoted(value);
    }
    return null;
  }

  /// The plain value of the top-level [key] in [text]: written on its own
  /// line, at the start of it, with any comment after it left out.
  static String? _field(String text, String key) {
    final value = RegExp(
      '^${RegExp.escape(key)}:[ \\t]*([^\\s#]+)',
      multiLine: true,
    ).firstMatch(text)?.group(1);
    return value == null ? null : _unquoted(value);
  }

  /// [value] without the quotes around it; null when nothing is left.
  static String? _unquoted(String value) {
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      final inner = value.substring(1, value.length - 1);
      return inner.isEmpty ? null : inner;
    }
    return value;
  }
}

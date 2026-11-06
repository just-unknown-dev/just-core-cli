/// What a new project is called, and its title written for each kind of
/// file.
library;

import 'dart:convert';

/// What a new project is called, and how its files name it.
final class ProjectNames {
  /// The names for the package [name], titled [title] (from the name when
  /// null).
  ProjectNames(this.name, {String? title})
    : title = title ?? _titleOf(name),
      app = '${_pascal(name)}App';

  /// The Dart package name: `space_rocks`.
  final String name;

  /// The project's name as people see it: `Space Rocks`.
  final String title;

  /// The app widget's class: `SpaceRocksApp`.
  final String app;

  static String _titleOf(String name) => name
      .split('_')
      .where((w) => w.isNotEmpty)
      .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  static String _pascal(String name) => _titleOf(name).replaceAll(' ', '');

  /// Why [title] can't be a project's title, or null when it can: it must
  /// have something besides spaces, and no control characters (a line
  /// break, a tab), which no file it goes into could hold as they are.
  static String? titleProblem(String title) {
    if (title.trim().isEmpty) return 'It is empty.';
    for (final c in title.runes) {
      if (c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0x2028 || c == 0x2029) {
        return 'It holds a control character (U+'
            '${c.toRadixString(16).toUpperCase().padLeft(4, '0')}): leave it '
            'out.';
      }
    }
    return null;
  }

  /// [text] for the inside of a Dart string literal quoted with `'`.
  static String dartString(String text) => text
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$');

  /// [text] for the inside of a YAML string quoted with `"`.
  static String yamlString(String text) =>
      text.replaceAll(r'\', r'\\').replaceAll('"', r'\"');

  /// [text] for the inside of a JSON string.
  static String jsonString(String text) {
    final quoted = jsonEncode(text);
    return quoted.substring(1, quoted.length - 1);
  }

  /// [text] for XML (a plist, an Android manifest): text or an attribute.
  static String xmlText(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// [text] for the inside of a C or C++ string literal (a runner's).
  static String cString(String text) =>
      text.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}

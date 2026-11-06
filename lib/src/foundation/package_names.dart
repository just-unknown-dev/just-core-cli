/// The naming rules shared by catalogs, manifests and generated code.
library;

/// Rules for package names (pub's) and the names written into generated code.
abstract final class PackageNames {
  /// The longest item id accepted.
  static const int maxIdLength = 64;

  /// Why [id] can't be a Dart package name (and so a package's id), or
  /// null if it can.
  ///
  /// Ids are lowercase letters, digits and underscores, start with a
  /// letter, and are not Dart reserved words — pub's rules for package
  /// names.
  static String? idProblem(String id) {
    if (id.isEmpty) return 'It is empty.';
    if (id.length > maxIdLength) {
      return 'It is longer than $maxIdLength characters.';
    }
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(id)) {
      return 'Use lowercase letters, digits and underscores, starting with a '
          'letter.';
    }
    if (_reservedWords.contains(id)) return '"$id" is a Dart reserved word.';
    if (isWindowsDevice(id)) {
      return '"$id" is a device name on Windows, where no folder can have it.';
    }
    return null;
  }

  /// Whether [name] is one of Windows's device names, in any case: `CON`,
  /// `PRN`, `AUX`, `NUL`, `COM0`–`COM9`, `LPT0`–`LPT9`, and `COM`/`LPT`
  /// with a superscript `¹`, `²` or `³` — which no file or folder there can
  /// be called (with or without an extension: the caller passes the part
  /// before the first dot).
  static bool isWindowsDevice(String name) => RegExp(
    r'^(con|prn|aux|nul|(com|lpt)[0-9¹²³])$',
  ).hasMatch(name.toLowerCase());

  /// Whether [id] is a valid package name.
  static bool isId(String id) => idProblem(id) == null;

  /// Whether [text] is a Dart name, optionally dotted (`MyPlugin` or
  /// `MyPlugin.extension`), and nothing else — so it can be written
  /// into generated code without letting anything else in.
  static bool isDottedIdentifier(String text) =>
      RegExp(r'^[A-Za-z_$][\w$]*(\.[A-Za-z_$][\w$]*)*$').hasMatch(text) &&
      !text.split('.').any(_reservedWords.contains);

  /// Whether [text] is a category id: lowercase words joined by `-`.
  static bool isCategory(String text) =>
      RegExp(r'^[a-z][a-z0-9]*(-[a-z0-9]+)*$').hasMatch(text) &&
      text.length <= 40 &&
      !isWindowsDevice(text);

  static const Set<String> _reservedWords = {
    'assert', 'break', 'case', 'catch', 'class', 'const', 'continue', //
    'default', 'do', 'else', 'enum', 'extends', 'false', 'final',
    'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow',
    'return', 'super', 'switch', 'this', 'throw', 'true', 'try', 'var',
    'void', 'while', 'with',
  };
}

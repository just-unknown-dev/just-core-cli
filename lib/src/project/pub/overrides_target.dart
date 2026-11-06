/// Which file pub reads its overrides from.
library;

import 'dart:io';

import '../just_project.dart';

/// Where a tool writes `dependency_overrides`.
///
/// While `pubspec_overrides.yaml` exists, pub ignores the
/// `dependency_overrides` in `pubspec.yaml` completely, so a tool must
/// write to the file pub actually reads ([active]). When that file is
/// ignored by git (as in the templates), a clone wouldn't have it, so the
/// same block is also written into `pubspec.yaml` ([mirror]): inert here,
/// effective everywhere else.
final class OverridesTarget {
  /// Overrides go to [active], and also to [mirror] when set.
  const OverridesTarget(this.active, {this.mirror});

  /// The file pub reads overrides from.
  final String active;

  /// The committed file that also gets them, when [active] isn't committed.
  final String? mirror;

  /// Both files, [active] first.
  List<String> get files => [active, ?mirror];

  /// Works out the target for [project].
  static Future<OverridesTarget> detect(JustProject project) async {
    if (!project.file(JustProject.overrides).existsSync()) {
      return const OverridesTarget(JustProject.pubspec);
    }
    final ignored = await isGitIgnored(project, JustProject.overrides);
    return OverridesTarget(
      JustProject.overrides,
      mirror: ignored ? JustProject.pubspec : null,
    );
  }

  /// Whether git ignores [relative] in [project]: asks git, and — where
  /// git isn't installed, or the project isn't in a repository — reads the
  /// project's `.gitignore` as git would ([ignoredBy]).
  static Future<bool> isGitIgnored(JustProject project, String relative) async {
    try {
      final result = await Process.run('git', [
        'check-ignore',
        '-q',
        relative,
      ], workingDirectory: project.root);
      if (result.exitCode == 0) return true;
      if (result.exitCode == 1) return false;
    } on ProcessException {
      // No git: read the ignore file.
    }
    final ignore = project.file('.gitignore');
    if (!ignore.existsSync()) return false;
    try {
      return ignoredBy(ignore.readAsStringSync(), relative);
    } on FileSystemException {
      return false;
    }
  }

  /// Whether the `.gitignore` [text] ignores the file [relative] (a path
  /// from the ignore file's folder, `/` between parts), as git reads it:
  /// `*`, `?` and `[…]` in a name, `**` across folders, a leading `/`
  /// anchoring a pattern, a pattern of one name matching at any depth, a
  /// trailing `/` matching only folders (a folder on the file's way), and
  /// the last matching line deciding — a `!` line un-ignores.
  static bool ignoredBy(String text, String relative) {
    final parts = relative.split('/');
    var ignored = false;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      var line = raw.trimRight();
      if (line.isEmpty || line.startsWith('#')) continue;
      final negate = line.startsWith('!');
      if (negate) line = line.substring(1);
      final folderOnly = line.endsWith('/');
      if (folderOnly) line = line.substring(0, line.length - 1);
      if (line.isEmpty) continue;
      final anchored = line.contains('/');
      if (line.startsWith('/')) line = line.substring(1);
      final pattern = _glob(line);
      // A folder on the file's way matches (and so does the file itself,
      // unless the pattern is for folders only).
      for (var n = 1; n <= parts.length; n++) {
        if (folderOnly && n == parts.length) break;
        final matches = anchored
            ? pattern.hasMatch(parts.take(n).join('/'))
            : pattern.hasMatch(parts[n - 1]);
        if (matches) {
          ignored = !negate;
          break;
        }
      }
    }
    return ignored;
  }

  /// A `.gitignore` pattern as a regular expression for a whole path.
  static RegExp _glob(String pattern) {
    final out = StringBuffer('^');
    for (var i = 0; i < pattern.length; i++) {
      final c = pattern[i];
      if (c == '*') {
        if (i + 1 < pattern.length && pattern[i + 1] == '*') {
          // `**/` is any number of folders; `**` alone, anything.
          i++;
          if (i + 1 < pattern.length && pattern[i + 1] == '/') {
            i++;
            out.write('(?:.*/)?');
          } else {
            out.write('.*');
          }
        } else {
          out.write('[^/]*');
        }
      } else if (c == '?') {
        out.write('[^/]');
      } else if (c == '[') {
        final end = pattern.indexOf(']', i + 1);
        if (end < 0) {
          out.write(r'\[');
        } else {
          var set = pattern.substring(i + 1, end).replaceAll(r'\', r'\\');
          if (set.startsWith('!')) set = '^${set.substring(1)}';
          out.write('[$set]');
          i = end;
        }
      } else if (c == r'\' && i + 1 < pattern.length) {
        out.write(RegExp.escape(pattern[++i]));
      } else {
        out.write(RegExp.escape(c));
      }
    }
    out.write(r'$');
    return RegExp(out.toString());
  }
}

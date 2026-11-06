/// The names `just` gives a project's files and folders.
library;

/// Where things are in a project, relative to its root, with `/` between
/// parts — the names alone, so code on any platform (the web included) can
/// use them. `JustProject` (in `package:just_core_cli/project.dart`) finds
/// them on disk.
abstract final class ProjectPaths {
  /// The project's pubspec.
  static const String pubspec = 'pubspec.yaml';

  /// The overrides file pub reads instead of the pubspec's overrides.
  static const String overrides = 'pubspec_overrides.yaml';

  /// The project's `just.json`: its title, tool set and entry points.
  static const String projectFile = 'just.json';

  /// The tools' scratch folder for what may be lost — `flutter clean`
  /// deletes `.dart_tool/` — such as the editor's heartbeat
  /// (`editor.lock`). Never what undoes a change: that is [changesDir].
  static const String workDir = '.dart_tool/just_core_cli';

  /// Where changes in progress keep what undoes them — journals, backups,
  /// folders moved aside, staging — and the project lock. Outside
  /// `.dart_tool/`, so a `flutter clean` after a crash can't take the only
  /// copies with it; it holds a `.gitignore` of its own (`*`), so git never
  /// sees it. (just_core_cli 0.1 kept them in [workDir]: a journal left
  /// there is still recovered.)
  static const String changesDir = '.just_changes';

  /// The folder installed packages go into.
  static const String packagesDir = 'packages';

  /// Where a change's replaced and removed folders go unless its tool keeps
  /// a trash of its own: `.just_trash/<tool>/<stamp>/`.
  static const String trashRoot = '.just_trash';
}

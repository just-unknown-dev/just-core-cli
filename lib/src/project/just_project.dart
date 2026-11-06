/// A project on disk.
library;

import 'dart:io';

import '../foundation/json_fields.dart';
import '../foundation/paths.dart';
import '../manifests/project_file.dart';
import '../manifests/project_paths.dart';
import 'file_writes.dart';

/// A Dart or Flutter project: the folder holding its `pubspec.yaml`.
///
/// Paths are relative to [root] and use `/` between parts, as lockfiles and
/// pubspecs write them.
base class JustProject {
  /// The project whose `pubspec.yaml` is in [root].
  JustProject(String root) : root = resolveDots(Directory(root).absolute.path);

  /// The project folder, absolute, with `/` between parts and no `.` or
  /// `..` parts.
  final String root;

  /// The project's pubspec ([ProjectPaths.pubspec]).
  static const String pubspec = ProjectPaths.pubspec;

  /// The overrides file pub reads instead of the pubspec's overrides
  /// ([ProjectPaths.overrides]).
  static const String overrides = ProjectPaths.overrides;

  /// The project's `just.json` ([ProjectPaths.projectFile]): its title, tool
  /// set and entry points.
  static const String projectFile = ProjectPaths.projectFile;

  /// The tools' scratch folder ([ProjectPaths.workDir]), for what may be
  /// lost: `flutter clean` deletes it.
  static const String workDir = ProjectPaths.workDir;

  /// Where changes in progress keep journals, backups, staging and the
  /// project lock ([ProjectPaths.changesDir]).
  static const String changesDir = ProjectPaths.changesDir;

  /// The folder installed packages go into ([ProjectPaths.packagesDir]).
  static const String packagesDir = ProjectPaths.packagesDir;

  /// The project holding [start] — the nearest folder at or above it with a
  /// `pubspec.yaml` — or null when there is none.
  static JustProject? find(String start) {
    var dir = Directory(start).absolute;
    while (true) {
      if (File('${dir.path}/$pubspec').existsSync()) {
        return JustProject(dir.path);
      }
      final parent = dir.parent;
      if (parent.path == dir.path) return null;
      dir = parent;
    }
  }

  /// The absolute path of [relative].
  String path(String relative) =>
      relative.isEmpty ? root : '$root/${normalPath(relative)}';

  /// [relative] as a file.
  File file(String relative) => File(path(relative));

  /// [relative] as a folder.
  Directory dir(String relative) => Directory(path(relative));

  /// [absolute] relative to [root], or null when it is outside it.
  String? relativeOf(String absolute) {
    final a = resolveDots(absolute);
    if (samePath(a, root)) return '';
    final prefix = root.endsWith('/') ? root : '$root/';
    final head = a.length >= prefix.length
        ? a.substring(0, prefix.length)
        : null;
    if (head == null || !samePath(head, prefix)) return null;
    return a.substring(prefix.length);
  }

  /// The path from [root] to [absolute]: relative — with `..` when it is
  /// outside the project — whenever both are on the same drive (or share),
  /// so a project and what it points at can move together; else
  /// [absolute].
  String pathTo(String absolute) {
    final target = resolveDots(absolute);
    final fromHead = pathRoot(root);
    final toHead = pathRoot(target);
    if (!samePath(fromHead, toHead)) return target;
    List<String> parts(String p, String head) =>
        p.substring(head.length).split('/').where((s) => s.isNotEmpty).toList();
    final from = parts(root, fromHead);
    final to = parts(target, toHead);
    var i = 0;
    while (i < from.length && i < to.length && samePath(from[i], to[i])) {
      i++;
    }
    final rel = [
      ...List.filled(from.length - i, '..'),
      ...to.skip(i),
    ].join('/');
    return rel.isEmpty ? '.' : rel;
  }

  /// The text of [relative], or null when it doesn't exist.
  String? readText(String relative) {
    final f = file(relative);
    return f.existsSync() ? f.readAsStringSync() : null;
  }

  /// Whether this folder holds a pubspec.
  bool get exists => file(pubspec).existsSync();

  /// The project's `just.json`, or the defaults when it has none. Throws
  /// [JsonFormatException] (naming the file) when it exists but is not
  /// valid.
  JustProjectFile readProjectFile() {
    final text = readText(projectFile);
    if (text == null) return const JustProjectFile();
    try {
      return JustProjectFile.parse(text);
    } on JsonFormatException catch (e) {
      throw e.inFile(projectFile);
    }
  }

  /// Saves [file] as the project's `just.json`.
  void writeProjectFile(JustProjectFile file) =>
      writeTextAtomic(this.file(projectFile), file.toText());
}

/// Whether [a] and [b] name the same path on this system: ignoring case on
/// Windows and macOS.
bool samePath(String a, String b) => Platform.isWindows || Platform.isMacOS
    ? a.toLowerCase() == b.toLowerCase()
    : a == b;

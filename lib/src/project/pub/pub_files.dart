/// Reading the files pub writes in `.dart_tool/`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../foundation/paths.dart';

/// The file [name] pub wrote in `.dart_tool/` for [projectRoot]: its own,
/// or — for a member of a pub workspace — the workspace root's.
@internal
File? resolvedPubFile(String projectRoot, String name) {
  final own = File('$projectRoot/.dart_tool/$name');
  if (own.existsSync()) return own;
  // pub leaves members a pointer to the workspace root, relative to
  // `.dart_tool/pub/`.
  final ref = File('$projectRoot/.dart_tool/pub/workspace_ref.json');
  final json = ref.existsSync() ? readJsonFile(ref) : null;
  final rel = json is Map ? json['workspaceRoot'] : null;
  if (rel is String && rel.isNotEmpty) {
    final root = File(rel).isAbsolute
        ? rel
        : '$projectRoot/.dart_tool/pub/${rel.replaceAll(r'\', '/')}';
    final file = File('$root/.dart_tool/$name');
    if (file.existsSync()) return file;
  }
  // A member pub hasn't written the pointer for: the nearest folder above.
  final pubspec = File('$projectRoot/pubspec.yaml');
  try {
    if (!pubspec.existsSync() ||
        !RegExp(
          r'^resolution\s*:\s*workspace\s*(#.*)?$',
          multiLine: true,
        ).hasMatch(pubspec.readAsStringSync())) {
      return null;
    }
  } on FileSystemException {
    return null;
  }
  var dir = Directory(projectRoot).absolute.parent;
  while (true) {
    final file = File('${dir.path}/.dart_tool/$name');
    if (file.existsSync()) return file;
    final up = dir.parent;
    if (up.path == dir.path) return null;
    dir = up;
  }
}

/// [value] if it is a list, else an empty one.
@internal
List<Object?> jsonList(Object? value) => value is List ? value : const [];

/// [file] as JSON, or null when it can't be read or isn't JSON.
@internal
Object? readJsonFile(File file) {
  try {
    return jsonDecode(file.readAsStringSync());
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  }
}

/// The file path of [uri] on this system, as [normalPath] writes it.
@internal
String pathOfUri(Uri uri) =>
    normalPath(uri.toFilePath(windows: Platform.isWindows));

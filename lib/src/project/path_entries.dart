/// The folders of the `PATH`, read once for everything that looks there.
library;

import 'dart:io';

import 'package:meta/meta.dart';

/// The folders on the `PATH` in [environment] (`Path` on Windows too), in
/// order: split at `;` on Windows ([windows], this platform by default)
/// and `:` elsewhere, each trimmed, with the quotes Windows lets an entry
/// have taken off, and empty ones left out.
@internal
List<String> pathEntries(Map<String, String> environment, {bool? windows}) {
  final onWindows = windows ?? Platform.isWindows;
  final path = environment['PATH'] ?? environment['Path'] ?? '';
  return [
    for (var dir in path.split(onWindows ? ';' : ':'))
      if ((dir = _unquoted(dir.trim())).isNotEmpty) dir,
  ];
}

String _unquoted(String dir) =>
    dir.length >= 2 && dir.startsWith('"') && dir.endsWith('"')
    ? dir.substring(1, dir.length - 1).trim()
    : dir;

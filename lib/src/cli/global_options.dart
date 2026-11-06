/// Reading the global options from a command line before it is parsed:
/// what `just` needs to know before it picks the commands that parse it.
library;

import 'package:meta/meta.dart';

/// Whether [flag] is in [args] before any `--` (after which arguments are
/// another program's).
@internal
bool hasFlagIn(List<String> args, String flag) {
  for (final a in args) {
    if (a == '--') return false;
    if (a == flag) return true;
  }
  return false;
}

/// [args] as far as they are `just`'s own: up to the first `--`, and up to
/// the name of a command in [passThrough] — `just flutter …`, whose
/// arguments, options and all, are the program's it runs. Options before
/// that name (`just --verbose flutter …`) are still `just`'s.
@internal
List<String> ownArguments(List<String> args, Set<String> passThrough) {
  final own = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') break;
    if (a == '--project') {
      own.add(a);
      if (i + 1 < args.length) own.add(args[++i]);
      continue;
    }
    if (!a.startsWith('-')) {
      // The command's name: past it, only a pass-through command's
      // arguments stop being `just`'s.
      if (passThrough.contains(a)) break;
      own.addAll(args.skip(i).takeWhile((a) => a != '--'));
      break;
    }
    own.add(a);
  }
  return own;
}

/// The folder `--project` names in [args], if any.
@internal
String? projectOptionIn(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') return null;
    if (a == '--project' && i + 1 < args.length) return args[i + 1];
    if (a.startsWith('--project=')) return a.substring('--project='.length);
  }
  return null;
}

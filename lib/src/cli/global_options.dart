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

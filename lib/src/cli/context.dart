/// What a command runs in: where it is, what it may print, and whether it
/// may ask.
library;

import 'dart:io';

import '../foundation/core_cli_version.dart';
import '../foundation/paths.dart';
import '../project/just_project.dart';
import 'launcher.dart';

/// The world one run of the tool sees. Commands read and print only through
/// this, so tests run them against a temporary folder and captured output.
final class JustContext {
  /// A context for a run in [workingDirectory], printing to [out] and [err],
  /// reading answers with [readLine].
  ///
  /// [color] is whether to print in colour ([JustContext.color]); by
  /// default only when printing to this process's own stdout and stderr,
  /// and they are a terminal that shows colours. Captured output ([out] or
  /// [err] given) is never coloured unless [color] says so.
  JustContext({
    String? workingDirectory,
    StringSink? out,
    StringSink? err,
    String? Function()? readLine,
    bool? interactive,
    Map<String, String>? environment,
    bool? color,
    this.invokedAs = 'just',
    this.version = justCoreCliVersion,
    this.launcher = const ProcessLauncher(),
  }) : workingDirectory = normalPath(
         workingDirectory ?? Directory.current.path,
       ),
       out = out ?? stdout,
       err = err ?? stderr,
       readLine = readLine ?? stdin.readLineSync,
       environment = environment ?? Platform.environment,
       interactive = interactive ?? _hasTerminal(),
       color =
           color ??
           (out == null &&
               err == null &&
               _colorTerminal(environment ?? Platform.environment)),
       indent =
           int.tryParse(
             (environment ?? Platform.environment)[indentVariable] ?? '',
           ) ??
           0;

  /// The variable that turns colour `always` on, `never`, or leaves it to
  /// the terminal (`auto`, or unset). `just` sets it to `never` for the
  /// programs it starts when it prints without colour itself (`--no-color`).
  static const colorVariable = 'JUST_CORE_CLI_COLOR';

  /// The variable holding how many spaces a plugin's lines are indented by
  /// at a terminal: set while `just` shows the plugin's run as part of one
  /// of its own steps (`Output.group`).
  static const indentVariable = 'JUST_CORE_CLI_INDENT';

  /// The folder the tool was run in.
  final String workingDirectory;

  /// Where results go. With `--json`, only the one JSON document.
  final StringSink out;

  /// Where messages for a person go: progress, warnings, errors.
  final StringSink err;

  /// Reads one line of the user's answer; null at the end of input.
  final String? Function() readLine;

  /// Whether a person is there to answer: stdin and stdout are a terminal.
  final bool interactive;

  /// Whether to print in colour, with the marks `✓ ! ✗` and live progress
  /// lines (`Output.style`). `--no-color` turns it off for the rest of the
  /// run.
  bool color;

  /// How many spaces lines printed at a terminal are indented by: the
  /// steps of a run shown inside another's ([indentVariable]).
  int indent;

  /// The environment variables.
  final Map<String, String> environment;

  /// The name the tool was started as — `just` or `ju` — for help and
  /// messages.
  final String invokedAs;

  /// This tool's version.
  final String version;

  /// Starts other programs: `dart run` for plugins, `flutter`.
  final Launcher launcher;

  /// The project the tool was run in: the nearest folder at or above
  /// [workingDirectory] with a `pubspec.yaml`, or the one [projectOverride]
  /// names when it holds one. Null when there is none.
  JustProject? get project {
    if (!_found) {
      final named = _projectOverride;
      if (named != null) {
        // A folder `--project` names is a project only with a pubspec in
        // it: a typo is no project, not a new one.
        final p = JustProject(resolve(named));
        _project = p.exists ? p : null;
      } else {
        _project = JustProject.find(workingDirectory);
      }
      _found = true;
    }
    return _project;
  }

  JustProject? _project;
  bool _found = false;

  /// [path], a folder or file the user named, as an absolute path: from
  /// [workingDirectory] when it is relative, and on Windows as Windows
  /// reads it — `\games` starts at the root of the working folder's drive,
  /// `C:games` in that drive's folder ([resolvePath]).
  String resolve(String path) =>
      resolvePath(workingDirectory, path, windows: Platform.isWindows);

  /// The folder `--project` named (absolute, or relative to
  /// [workingDirectory]), when it did. Setting it changes [project] from
  /// then on.
  String? get projectOverride => _projectOverride;
  set projectOverride(String? folder) {
    if (folder == _projectOverride) return;
    _projectOverride = folder;
    _found = false;
  }

  String? _projectOverride;

  static bool _hasTerminal() {
    try {
      return stdin.hasTerminal && stdout.hasTerminal;
    } on Object {
      return false;
    }
  }

  /// Whether this process's stdout and stderr show colours, by
  /// [environment]: [colorVariable] first, then the `NO_COLOR` convention
  /// (any value turns colour off) and a `dumb` terminal, then whether both
  /// streams are a terminal that reads ANSI escapes.
  static bool _colorTerminal(Map<String, String> environment) {
    switch (environment[colorVariable]) {
      case 'always':
        return true;
      case 'never':
        return false;
    }
    if ((environment['NO_COLOR'] ?? '').isNotEmpty) return false;
    if (environment['TERM'] == 'dumb') return false;
    try {
      return stdout.hasTerminal &&
          stderr.hasTerminal &&
          stdout.supportsAnsiEscapes &&
          stderr.supportsAnsiEscapes;
    } on Object {
      return false;
    }
  }
}

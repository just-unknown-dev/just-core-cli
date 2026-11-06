/// Starting a plugin: `dart run <package>:just_plugin`, with what it is
/// told about the run.
library;

import 'dart:io';

import 'package:meta/meta.dart';

import '../../manifests/plugin_manifest.dart';
import '../../project/just_project.dart';
import '../../project/pub/flutter_sdk.dart';
import '../context.dart';
import '../flutter_choice.dart';
import '../project_pin.dart';
import 'plugin.dart';

/// [args] with [options] added before the first `--` (at the end when
/// there is none): after a `--`, a plugin passes arguments on untouched, so
/// an option there would never reach it.
@internal
List<String> withOptions(List<String> args, List<String> options) {
  final at = args.indexOf('--');
  return at < 0
      ? [...args, ...options]
      : [...args.take(at), ...options, ...args.skip(at)];
}

/// Runs [plugin] with [args] — `dart run <package>:just_plugin` in the
/// project, or `dart pub global run` for a global one — telling it the
/// project, the user's folder and the name `just` was started as. With
/// [toStderr], what it prints goes to stderr (for a `--json` run of a
/// command that calls a plugin on the way); with [stdout], what it prints
/// on stdout goes there (its `--json` document) and the rest to stderr.
/// [project] replaces the run's own (`just create` runs the new project's
/// plugin).
@internal
Future<int> launchPlugin(
  JustContext context,
  Plugin plugin,
  List<String> args, {
  JustProject? project,
  bool toStderr = false,
  StringSink? stdout,
}) async {
  project ??= context.project;
  final sdk = await SdkLocator.find(
    project?.root ?? context.workingDirectory,
    environment: context.environment,
  );
  final entry = '${plugin.package}:${PluginManifest.entryPoint}';
  final inProject = plugin.scope == PluginScope.project && project != null;
  return context.launcher.run(
    dartExecutable(sdk),
    inProject
        ? ['run', entry, ...args]
        : ['pub', 'global', 'run', entry, ...args],
    workingDirectory: inProject ? project.root : context.workingDirectory,
    environment: {
      'JUST_CORE_CLI_PROTOCOL': '1',
      'JUST_CORE_CLI_INVOKED_AS': context.invokedAs,
      'JUST_CORE_CLI_VERSION': context.version,
      'JUST_CORE_CLI_CWD': context.workingDirectory,
      'JUST_CORE_CLI_PROJECT': ?project?.root,
      'FLUTTER_ROOT': ?sdk?.root,
      // A `just` the plugin starts is a run of its own, not this one handed
      // over: it may hand over again.
      ProjectPin.delegatedVariable: '',
      // `--no-color` holds for the plugin too; inside a step of this run
      // (`Output.group`), its lines sit indented under the step's title.
      JustContext.colorVariable: ?(context.color ? null : 'never'),
      // Asked about the project's Flutter already: not again in there.
      flutterCheckedVariable: ?(flutterChecked(context) ? '1' : null),
      JustContext.indentVariable: ?(context.indent > 0
          ? '${context.indent}'
          : null),
    },
    toStderr: toStderr,
    stdout: stdout,
  );
}

/// The Dart to run plugins with: the project's Flutter SDK's, else the one
/// running this tool, else `dart` on the PATH.
@internal
String dartExecutable(FlutterSdk? sdk) {
  if (sdk != null && File(sdk.dart).existsSync()) return sdk.dart;
  final self = Platform.resolvedExecutable;
  final base = self.replaceAll(r'\', '/').split('/').last.toLowerCase();
  if (base == 'dart' || base == 'dart.exe') return self;
  return 'dart';
}

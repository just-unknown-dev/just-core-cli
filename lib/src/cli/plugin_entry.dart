/// A plugin's entry point: `runJustPlugin`.
library;

import '../foundation/core_cli_version.dart';
import 'command.dart';
import 'context.dart';
import 'global_options.dart';
import 'project_pin.dart';
import 'runner.dart';

/// Runs a plugin's [commands] on [args] — what a package's
/// `bin/just_plugin.dart` calls:
///
/// ```dart
/// import 'dart:io';
///
/// import 'package:just_core_cli/just_core_cli.dart';
/// import 'package:my_plugin/commands.dart';
///
/// Future<void> main(List<String> args) async =>
///     exitCode = await runJustPlugin(args, [MyPluginCommand()]);
/// ```
///
/// `just` runs it with `dart run <package>:just_plugin`, passing the whole
/// command line (the plugin's own command name first) and, in the
/// environment, the name it was started as (`JUST_CORE_CLI_INVOKED_AS`), the
/// project (`JUST_CORE_CLI_PROJECT`) and the folder the user was in
/// (`JUST_CORE_CLI_CWD`). The plugin gets the same global options, help, `--json`
/// output and exit codes as the tool's own commands.
Future<int> runJustPlugin(
  List<String> args,
  List<JustCommand> commands, {
  JustContext? context,
}) {
  final base = context ?? JustContext();
  final env = base.environment;
  final ctx =
      context ??
      JustContext(
        workingDirectory: env[ProjectPin.cwdVariable],
        invokedAs: env['JUST_CORE_CLI_INVOKED_AS'] ?? 'just',
        version: env['JUST_CORE_CLI_VERSION'] ?? justCoreCliVersion,
      );
  final project = projectOptionIn(args) ?? env['JUST_CORE_CLI_PROJECT'];
  if (project != null && project.isNotEmpty) ctx.projectOverride = project;
  return JustRunner(ctx, commands: commands).run(args);
}

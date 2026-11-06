/// What a run of `just` itself is made of: its own commands, and the
/// context it runs in.
library;

import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/context.dart';
import '../cli/project_pin.dart';
import 'check_command.dart';
import 'create_command.dart';
import 'dev_command.dart';
import 'doctor_command.dart';
import 'flutter_command.dart';
import 'sdk_command.dart';
import 'upgrade_command.dart';
import 'version_command.dart';

/// The built-in commands whose arguments are all the program's they run
/// (`just flutter …`, `just dart …`): `just` reads its own options only
/// before their name.
@internal
const passThroughCommandNames = {'flutter', 'dart'};

/// The commands built into `just`: those every project of the ecosystem
/// has. A product's own commands come from its plugin.
@internal
List<JustCommand> builtInCommands() => [
  CheckCommand(),
  CreateCommand(),
  FlutterCommand.dart(),
  DevCommand(),
  DoctorCommand(),
  FlutterCommand.flutter(),
  SdkCommand(),
  UpgradeCommand(),
  VersionCommand(),
];

/// The context for a real run in [environment] (this process's when
/// null): the user's folder is the one `just` was started in, or — for a
/// run handed over from a global `just` ([ProjectPin.delegatedVariable]
/// is `1`) — the one that `just` was started in, under the name it was
/// started as. Those variables mean nothing otherwise: a `just` a plugin
/// starts inherits the plugin's, and is a run of its own.
@internal
JustContext contextForRun(
  String invokedAs, {
  Map<String, String>? environment,
}) {
  final base = JustContext(invokedAs: invokedAs, environment: environment);
  final env = base.environment;
  if (env[ProjectPin.delegatedVariable] != '1') return base;
  final cwd = env[ProjectPin.cwdVariable];
  final asName = env['JUST_CORE_CLI_INVOKED_AS'];
  if (cwd == null && asName == null) return base;
  return JustContext(
    workingDirectory: cwd,
    invokedAs: asName ?? invokedAs,
    environment: environment,
  );
}

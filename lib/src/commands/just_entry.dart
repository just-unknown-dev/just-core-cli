/// The `just` tool's entry point: `runJust`.
library;

import 'dart:io';

import '../cli/context.dart';
import '../cli/flutter_choice.dart';
import '../cli/global_options.dart';
import '../cli/output.dart';
import '../cli/plugins/plugin.dart';
import '../cli/plugins/plugin_command.dart';
import '../cli/plugins/plugin_discovery.dart';
import '../cli/plugins/plugin_finder.dart';
import '../cli/plugins/plugin_launch.dart';
import '../cli/plugins/plugin_trust.dart';
import '../cli/plugins/trust_prompt.dart';
import '../cli/project_pin.dart';
import '../cli/runner.dart';
import '../foundation/json_fields.dart';
import '../project/just_project.dart';
import '../project/pub/flutter_sdk.dart';
import '../reporting/command_failures.dart';
import 'built_in_commands.dart';
import 'version_command.dart';

/// Runs the `just` tool on [args] and returns its exit code.
///
/// [invokedAs] is the name it was started as — `just`, or `ju` for people
/// whose `just` is another program — and shows in help and messages.
/// [context] replaces the real terminal and folder, for tests.
///
/// `--version` before the command name prints this tool's version (and
/// the project's pinned one, when it differs). Otherwise, in a project that
/// pins another version of just_core_cli, the run is handed to that version
/// ([ProjectPin]) — except `upgrade`, which moves the pin. Else the tool's
/// own commands run, and the commands plugins add: the project's packages'
/// first, then packages activated globally, the ecosystem's own winning a
/// name clash. `help <a plugin's command> [subcommand…]` is that plugin's
/// own help.
Future<int> runJust(
  List<String> args, {
  String invokedAs = 'just',
  JustContext? context,
}) async {
  final ctx = context ?? contextForRun(invokedAs);
  // `just flutter …` and `just dart …` pass everything after their name on:
  // only what comes before it is `just`'s.
  final own = ownArguments(args, passThroughCommandNames);
  final project = projectOptionIn(own);
  if (project != null) ctx.projectOverride = project;
  final json = hasFlagIn(own, '--json');
  if (hasFlagIn(own, '--no-color')) ctx.color = false;
  final lead = _lead(args);

  if (lead.version) {
    return JustRunner(
      ctx,
      commands: [VersionCommand()],
    ).run(['version', if (json) '--json']);
  }

  try {
    final handedOver = await _handOver(ctx, args, lead.command, json: json);
    if (handedOver != null) return handedOver;
  } on CommandFailure catch (e) {
    return _failBeforeRunner(ctx, e.message, e.exitCode, json: json);
  } on ProcessException catch (e) {
    return _failBeforeRunner(
      ctx,
      'Could not start ${e.executable}: ${e.message.trim()}.',
      ExitCodes.failure,
      json: json,
    );
  } on Object catch (e) {
    // An unreadable pubspec, a broken package config: a message, not a
    // stack trace.
    return _failBeforeRunner(ctx, _describe(e), ExitCodes.failure, json: json);
  }

  final problems = <String>[];
  final builtIn = builtInCommands();
  final List<PluginCommand> plugins;
  try {
    plugins = discoverPluginCommands(
      ctx,
      taken: {for (final c in builtIn) c.name, 'help'},
      problems: problems,
    );
  } on Object catch (e) {
    return _failBeforeRunner(ctx, _describe(e), ExitCodes.failure, json: json);
  }
  final runner = JustRunner(ctx, commands: [...builtIn, ...plugins])
    ..argParser.addFlag(
      'version',
      negatable: false,
      help: "Print the tool's version (before a command's name).",
    );
  if (hasFlagIn(own, '--verbose') || hasFlagIn(own, '-v')) {
    for (final p in problems) {
      ctx.err.writeln('! $p');
    }
  }
  return runner.run(args);
}

/// The commands never handed to a project's own just_core_cli: `upgrade`
/// moves the pin itself, and the Flutter SDK commands work on this
/// machine's SDKs, whichever `just` the project pins — an older one
/// doesn't have them.
const _neverHandedOver = {'upgrade', 'sdk', ...passThroughCommandNames};

/// The command [args] name — the first word that is neither an option nor
/// `--project`'s value — and whether `--version` comes before it.
({String? command, bool version}) _lead(List<String> args) {
  var version = false;
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') break;
    if (a == '--project') {
      i++;
      continue;
    }
    if (a.startsWith('-')) {
      if (a == '--version') version = true;
      continue;
    }
    return (command: a, version: version);
  }
  return (command: null, version: version);
}

/// [error] as a person reads it: a file's path and the system's reason for
/// a [FileSystemException], the message of anything else that has one.
String _describe(Object error) => switch (error) {
  FileSystemException(:final message, :final path, :final osError) =>
    '$message${path == null ? '' : ' ($path)'}'
        '${osError == null ? '' : ': ${osError.message}'}',
  CommandFailure(:final message) => message,
  FormatException(:final message) => message,
  _ => 'Unexpected error: $error',
};

/// A failure before the runner started: [message] on stderr, and with
/// `--json` the document saying so.
int _failBeforeRunner(
  JustContext ctx,
  String message,
  int code, {
  required bool json,
}) {
  Output(ctx, json: json)
    ..failure(message)
    ..finish(command: ctx.invokedAs, exitCode: code, error: message);
  return code;
}

/// Runs [args] with the project's own just_core_cli when it pins another
/// version, returning its exit code; null when this one should run.
/// [command] is the command [args] name; with [json], what pub prints on
/// the way goes to stderr.
///
/// The project's just_core_cli is code the project chose, so it gets the
/// run only under the plugins' trust rule ([_mayHandOver]).
Future<int?> _handOver(
  JustContext ctx,
  List<String> args,
  String? command, {
  required bool json,
}) async {
  final project = ctx.project;
  if (project == null) return null;
  if (ctx.environment[ProjectPin.delegatedVariable] == '1') return null;
  if (!ProjectPin.declares(project)) return null;
  // `upgrade` moves the pin itself: it runs as this version, newer or not.
  if (_neverHandedOver.contains(command)) return null;
  var sdk = await SdkLocator.find(project.root, environment: ctx.environment);
  if (!ProjectPin.resolved(project)) {
    // Help needs no packages: this just gives it.
    if (command == null || command == 'help') return null;
    // Fetched with the Flutter the project pins — installed when the user
    // says so — or pub writes another's into the project.
    final own = ownArguments(args, passThroughCommandNames);
    sdk = await pinnedFlutter(
      ctx,
      Output(ctx, json: json),
      yes: hasFlagIn(own, '--yes') || hasFlagIn(own, '-y'),
      root: project.root,
    );
    // A fresh clone: get its packages, as `dart run` would, to learn which
    // just it pins.
    ctx.err.writeln(
      "This project pins its own just; getting its packages first.",
    );
    final code = await ctx.launcher.run(
      sdk?.flutter ?? 'dart',
      ['pub', 'get'],
      workingDirectory: project.root,
      toStderr: json,
    );
    if (code != 0) {
      ctx.err.writeln(
        '! pub get failed (exit code $code), so this just (${ctx.version}) '
        'runs the command, not the one the project pins.',
      );
      return null;
    }
  }
  final pinned = ProjectPin.resolvedVersion(project);
  if (pinned == null || pinned == ctx.version) return null;
  if (!_mayHandOver(ctx, project, args, pinned)) return null;
  final own = ownArguments(args, passThroughCommandNames);
  if (hasFlagIn(own, '--verbose') || hasFlagIn(own, '-v')) {
    ctx.err.writeln(
      'Using the project\'s just_core_cli $pinned (this is ${ctx.version}).',
    );
  }
  return ctx.launcher.run(
    dartExecutable(sdk),
    ['run', 'just_core_cli:just', ...args],
    workingDirectory: project.root,
    environment: {
      ProjectPin.delegatedVariable: '1',
      ProjectPin.cwdVariable: ctx.workingDirectory,
      'JUST_CORE_CLI_INVOKED_AS': ctx.invokedAs,
      'FLUTTER_ROOT': ?sdk?.root,
      // `--no-color` holds for the version the run goes to, and so does
      // the answer about the project's Flutter.
      JustContext.colorVariable: ?(ctx.color ? null : 'never'),
      flutterCheckedVariable: ?(flutterChecked(ctx) ? '1' : null),
    },
  );
}

/// Whether the run may go to [project]'s own just_core_cli [pinned]: when
/// it is the ecosystem's (pub.dev, github.com/just-unknown-dev, or a
/// checkout of the user's own: [PluginTrust.isOfficialSource]), or the
/// user allowed `just_core_cli` (the project's `just.json` or their
/// `plugins.json`, as a plugin is allowed). Otherwise, with a person to
/// ask and no `--yes`, it asks, saving a yes in `just.json`; without one,
/// this `just` runs the command, and says how to allow the hand-over.
bool _mayHandOver(
  JustContext ctx,
  JustProject project,
  List<String> args,
  String pinned,
) {
  const name = 'just_core_cli';
  final source = PluginFinder.sourceOf(project, name) ?? PluginSource.unknown;
  if (PluginTrust.isOfficialSource(name, source)) return true;
  final allowed = [
    ...UserPluginAllowList.read(environment: ctx.environment),
    ..._allowedIn(project),
  ];
  if (allowed.contains(name)) return true;
  ctx.err.writeln(
    'This project runs its own just_core_cli $pinned, from '
    '${describePluginSource(source)} — not from pub.dev, '
    'github.com/${PluginTrust.ecosystemOwner} or a checkout of yours. Handing '
    'the run to it would run its code on this machine.',
  );
  final own = ownArguments(args, passThroughCommandNames);
  final yes = hasFlagIn(own, '--yes') || hasFlagIn(own, '-y');
  if (ctx.interactive && !yes) {
    ctx.err.write('Allow it in this project? [y/N] ');
    final answer = ctx.readLine()?.trim().toLowerCase() ?? '';
    if (answer == 'y' || answer == 'yes') {
      project.writeProjectFile(project.readProjectFile().allowing(name));
      ctx.err.writeln('Allowed $name (saved in just.json).');
      return true;
    }
  }
  ctx.err.writeln(
    '! Not handed over: this just (${ctx.version}) runs the command. To hand '
    'runs over, add "$name" to "plugins": {"allowed": [...]} in just.json'
    '${yes ? ' (--yes never allows it)' : ''}.',
  );
  return false;
}

/// The plugins [project]'s `just.json` allows; none when it can't be read
/// (the command that runs next says why).
List<String> _allowedIn(JustProject project) {
  try {
    return project.readProjectFile().allowedPlugins;
  } on JsonFormatException {
    return const [];
  }
}

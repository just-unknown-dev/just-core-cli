/// Asking the user whether a plugin may run, and saying how to allow one.
library;

import 'package:meta/meta.dart';

import '../../project/just_project.dart';
import '../command.dart';
import '../context.dart';
import 'plugin.dart';
import 'plugin_trust.dart';

/// What came of [askPluginTrust].
@internal
enum PluginTrustAnswer {
  /// The plugin may run: it is the ecosystem's own, or was allowed before.
  trusted,

  /// The user allowed it just now; the answer is saved.
  allowedNow,

  /// The user said no.
  declined,

  /// Nobody was asked: `--yes` was given (it never allows a plugin), or
  /// there is no terminal.
  notAsked,
}

/// Whether [plugin] may run for [command], asking the user when it isn't
/// trusted yet ([PluginTrust]) and there is a terminal and no `--yes`. The
/// user's [UserPluginAllowList] allows a plugin everywhere — a project's
/// too, so a CI or a team behind a package mirror can allow one before any
/// project exists; a project's `just.json` allows it there. A yes is saved
/// in `just.json` for a project's plugin, in the user's list for a global
/// one. [adds] names what it would run
/// (a command, or a hook), for the question. [project] is the project the
/// plugin is in, when it is not the run's own (`just create`'s new one).
@internal
PluginTrustAnswer askPluginTrust(
  JustCommand command,
  Plugin plugin, {
  required String adds,
  JustProject? project,
}) {
  final context = command.context;
  project ??= context.project;
  final global = plugin.scope == PluginScope.global || project == null;
  final allowed = [
    ...UserPluginAllowList.read(environment: context.environment),
    if (!global) ...project.readProjectFile().allowedPlugins,
  ];
  if (PluginTrust.trusted(plugin, allowed)) return PluginTrustAnswer.trusted;

  final version = plugin.version;
  final official = PluginTrust.official.contains(plugin.package);
  command.output.info(
    '${plugin.package}${version == null ? '' : ' $version'} adds '
    '`${context.invokedAs} $adds`. A plugin runs its own code on this '
    'machine.${official ? ' (Its name is one of the ecosystem\'s, but it '
              'comes from ${describePluginSource(plugin.source)}, not from a local '
              'checkout or github.com/${PluginTrust.ecosystemOwner}.)' : ''}',
  );
  if (command.yes || !context.interactive) return PluginTrustAnswer.notAsked;
  final where = global ? 'for your user' : 'in this project';
  context.err.write('Allow ${plugin.package} to run $where? [y/N] ');
  final answer = context.readLine()?.trim().toLowerCase() ?? '';
  if (answer != 'y' && answer != 'yes') return PluginTrustAnswer.declined;
  if (global) {
    UserPluginAllowList.add(plugin.package, environment: context.environment);
    command.output.info(
      'Allowed ${plugin.package} '
      '(saved in ${UserPluginAllowList.path(environment: context.environment)}).',
    );
  } else {
    project.writeProjectFile(
      project.readProjectFile().allowing(plugin.package),
    );
    command.output.info('Allowed ${plugin.package} (saved in just.json).');
  }
  return PluginTrustAnswer.allowedNow;
}

/// Whether [plugin] may run for [command]: [askPluginTrust]'s answer, as a
/// yes or a no.
@internal
bool mayRunPlugin(
  JustCommand command,
  Plugin plugin, {
  required String adds,
  JustProject? project,
}) => switch (askPluginTrust(command, plugin, adds: adds, project: project)) {
  PluginTrustAnswer.trusted || PluginTrustAnswer.allowedNow => true,
  PluginTrustAnswer.declined || PluginTrustAnswer.notAsked => false,
};

/// Where [source] is, as the question about a package from it says.
@internal
String describePluginSource(PluginSource source) => switch (source.kind) {
  PluginSourceKind.hosted => 'a package server (${source.url ?? 'pub.dev'})',
  PluginSourceKind.git => 'the git repository ${source.url}',
  PluginSourceKind.store => 'a community item the Asset Store installed',
  PluginSourceKind.unknown => 'a source no pubspec.lock names',
  PluginSourceKind.path =>
    'the folder ${source.path}, which came with the project (it is no '
        'checkout of its own)',
  PluginSourceKind.sdk => 'an SDK',
};

/// How to allow [plugin] by hand: the file and the entry to add. [project]
/// is the project the plugin is in, when it is not the run's own.
@internal
String howToAllowPlugin(
  JustContext context,
  Plugin plugin, {
  JustProject? project,
}) {
  if (plugin.scope == PluginScope.global ||
      (project ?? context.project) == null) {
    final path =
        UserPluginAllowList.path(environment: context.environment) ??
        'plugins.json in your just_core_cli settings folder';
    return 'add "${plugin.package}" to "allowed" in $path';
  }
  final user = UserPluginAllowList.path(environment: context.environment);
  return 'add "${plugin.package}" to "plugins": {"allowed": [...]} in '
      'just.json${user == null ? '' : ' (this project), or to "allowed" in $user (every project)'}';
}

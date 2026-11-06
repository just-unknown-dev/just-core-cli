/// Which commands the plugins a run can see add, and which plugin wins a
/// name.
library;

import 'package:meta/meta.dart';

import '../context.dart';
import 'plugin.dart';
import 'plugin_command.dart';
import 'plugin_finder.dart';
import 'plugin_trust.dart';

/// The commands the plugins [context] can see add: the project's packages'
/// first, then those activated globally (a package in both counts once, as
/// the project's). The ecosystem's own plugins ([PluginTrust.isOfficial])
/// win a name clash; among the rest the first wins. Names in [taken] (the
/// tool's own) are never given to a plugin. Every clash, and every broken
/// manifest, is said in [problems].
@internal
List<PluginCommand> discoverPluginCommands(
  JustContext context, {
  required Set<String> taken,
  List<String>? problems,
}) {
  final project = context.project;
  final plugins = [
    if (project != null) ...PluginFinder.inProject(project, problems: problems),
  ];
  final inProject = {for (final p in plugins) p.package};
  for (final p in PluginFinder.global(
    environment: context.environment,
    problems: problems,
  )) {
    if (!inProject.contains(p.package)) plugins.add(p);
  }
  return pluginCommands(plugins, taken, problems: problems);
}

/// The commands [plugins] add, left out where [taken] (the tool's own) or
/// another plugin already has the name; each clash is said in [problems].
///
/// The ecosystem's own plugins ([PluginTrust.isOfficial]) come first, their
/// shortcuts included (an official plugin's shortcut beats another plugin's
/// command of that name); then the rest. Within each, commands before shortcuts, and
/// plugins in their order.
@internal
List<PluginCommand> pluginCommands(
  List<Plugin> plugins,
  Set<String> taken, {
  List<String>? problems,
}) {
  final owners = <String, String>{for (final t in taken) t: 'just itself'};
  final out = <PluginCommand>[];
  void add(PluginCommand c) {
    final owner = owners[c.name];
    if (owner == null) {
      owners[c.name] = c.plugin.package;
      out.add(c);
    } else {
      problems?.add(
        '${c.plugin.package} adds `${c.name}`, but $owner has that name; '
        "${c.plugin.package}'s was left out.",
      );
    }
  }

  for (final group in [
    plugins.where(PluginTrust.isOfficial).toList(),
    plugins.where((p) => !PluginTrust.isOfficial(p)).toList(),
  ]) {
    for (final p in group) {
      p.manifest.commands.forEach((name, summary) {
        add(PluginCommand(p, name, summary));
      });
    }
    for (final p in group) {
      p.manifest.shortcuts.forEach((name, target) {
        add(PluginCommand(p, name, '', prefix: target.split(' ')));
      });
    }
  }
  return out;
}

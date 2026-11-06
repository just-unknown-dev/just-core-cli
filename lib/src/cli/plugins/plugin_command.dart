/// The commands plugins add, as `just` shows and runs them.
library;

import 'package:args/args.dart';

import '../../reporting/command_failures.dart';
import '../command.dart';
import '../flutter_choice.dart';
import 'plugin.dart';
import 'plugin_launch.dart';
import 'plugin_trust.dart';
import 'trust_prompt.dart';

/// A command a plugin adds: listed from its `just_plugin.json`, and run as
/// `dart run <package>:just_plugin <command> <arguments>` — in the project
/// for the project's plugins, with `dart pub global run` for global ones.
///
/// Everything after the command's name goes to the plugin untouched, so
/// its own help (`just hello --help`) and options work; `--json`, `--yes`
/// and `--verbose` given before the name are passed on too. A plugin that
/// isn't the ecosystem's own ([PluginTrust]) asks once before it first
/// runs; `--yes` never answers that question.
final class PluginCommand extends JustCommand {
  /// The command [name] that [plugin] adds, described by [pluginSummary]. A
  /// shortcut runs [prefix] (`hello world`) instead of [name].
  PluginCommand(this.plugin, this.name, this.pluginSummary, {this.prefix});

  /// The plugin that runs it.
  final Plugin plugin;

  @override
  final String name;

  /// The plugin's one-line description of it.
  final String pluginSummary;

  /// For a shortcut: the plugin command it stands for.
  final List<String>? prefix;

  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  bool get printsOwnDocument => true;

  @override
  String get description {
    final what = prefix == null
        ? pluginSummary
        : 'Same as `${prefix!.join(' ')}`.';
    return '$what [${plugin.package}]';
  }

  @override
  String get invocation => '${context.invokedAs} $name <arguments>';

  @override
  Future<int> run() async {
    switch (askPluginTrust(this, plugin, adds: name)) {
      case PluginTrustAnswer.trusted || PluginTrustAnswer.allowedNow:
        break;
      case PluginTrustAnswer.declined:
        throw CommandFailure(
          '${plugin.package} was not allowed to run. To allow it later, '
          '${howToAllowPlugin(context, plugin)}.',
        );
      case PluginTrustAnswer.notAsked:
        throw CommandFailure(
          '${plugin.package} is not allowed to run here yet, and '
          '${yes ? '--yes does not allow a plugin: it runs its own code' : 'there is nobody to ask'}. '
          'To allow it, ${howToAllowPlugin(context, plugin)}, or run the '
          'command in a terminal without --yes to be asked.',
        );
    }
    output.detail('Running ${plugin.package} (${plugin.scope.name} plugin).');
    // The project's Flutter — the version it pins, installed when the user
    // says so — before the plugin runs with it.
    if (context.project case final project?) {
      await pinnedFlutter(context, output, yes: yes, root: project.root);
    }
    // The flags given before the name go to the plugin too — before any
    // `--`, after which arguments are the plugin's to pass on.
    final options = rest.takeWhile((a) => a != '--').toList();
    return launchPlugin(
      context,
      plugin,
      withOptions(
        [...?prefix, if (prefix == null) name, ...rest],
        [
          if (output.json && !options.contains('--json')) '--json',
          if (yes && !options.contains('--yes')) '--yes',
          if (output.verbose && !options.contains('--verbose')) '--verbose',
        ],
      ),
    );
  }
}

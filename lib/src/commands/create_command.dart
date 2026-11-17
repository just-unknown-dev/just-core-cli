/// `just create`: a new project of one of the ecosystem's kinds.
library;

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/flutter_choice.dart';
import '../cli/plugins/plugin.dart';
import '../cli/plugins/plugin_finder.dart';
import '../cli/plugins/trust_prompt.dart';
import '../fetch/http_fetcher.dart';
import '../fetch/plugin_flutter_pin.dart';
import '../foundation/package_names.dart';
import '../manifests/package_set.dart';
import '../manifests/plugin_manifest.dart';
import '../manifests/project_file.dart';
import '../manifests/pubspec_constraints.dart';
import '../project/dev_links.dart';
import '../project/file_writes.dart';
import '../project/just_project.dart';
import '../project/pub/flutter_sdk.dart';
import '../reporting/command_failures.dart';
import '../scaffold/git_ignores.dart';
import '../scaffold/project_names.dart';
import 'hook_run.dart';

/// `just create <folder> [--kind <kind>]`: `flutter create`, then `just.json`
/// and the tools — just_core_cli and the kind's plugin — as plain dev
/// dependencies on pub.dev versions (with `--local`, `pubspec_overrides.yaml`
/// also points every just_* package in those folders at its checkout), then
/// the kind's plugin fills the project in: its `create` hook. On a failure
/// the folder is deleted when this run made it, or emptied when it was
/// there already, empty; anything that can't be deleted (a file in use) is
/// named.
///
/// The hook owns the pubspec from then on, and must keep those two dev
/// dependencies, on one line each, so `just upgrade` can move them. It gets
/// `--title`, `--org`, `--platforms`, `--template`, `--source` and
/// `--local` (one for each folder) as given, each as one `--name=value`
/// argument (so a value that starts with `-` stays a value), and `--yes`,
/// `--json` and `--verbose` only when the run had them. The versions of its own packages are the
/// plugin's to choose; `just.json`'s `set` is the tool set's id.
@internal
final class CreateCommand extends JustCommand {
  /// The command and its options.
  CreateCommand() {
    final kinds = ToolSet.current.kinds;
    argParser
      ..addOption(
        'kind',
        allowed: kinds.keys,
        allowedHelp: {
          for (final e in kinds.entries)
            e.key: 'Filled in by ${e.value} (its `create` hook).',
        },
        defaultsTo: kinds.keys.firstOrNull,
        help: 'What to make.',
      )
      ..addOption(
        'template',
        abbr: 't',
        help:
            "What to start from, passed to the kind's plugin (default: its "
            'own empty project).',
      )
      ..addOption(
        'title',
        help:
            "The project's name as people see it (default: from the "
            'folder).',
      )
      ..addOption(
        'org',
        defaultsTo: 'com.example',
        help: 'The reverse-domain organisation, for app ids.',
      )
      ..addOption(
        'platforms',
        defaultsTo: 'windows,macos,linux,android,ios,web',
        help: 'The platforms to create, separated by commas.',
      )
      ..addMultiOption(
        'local',
        valueHelp: 'folder',
        splitCommas: false,
        help:
            "Point the ecosystem's packages at local checkouts in this folder "
            '(pubspec_overrides.yaml), for working on the ecosystem; repeat '
            'for several, such as packages/ and plugins/.',
      )
      ..addMultiOption(
        'source',
        valueHelp: 'catalog',
        help:
            "Where the kind's plugin finds a --template, passed to it; repeat "
            'for several.',
      );
  }

  @override
  String get name => 'create';

  @override
  String get description {
    final kinds = ToolSet.current.kinds.keys;
    return kinds.isEmpty
        ? 'Make a new project.'
        : 'Make a new project of one of the kinds the tools know '
              '(${kinds.first} by default).';
  }

  @override
  String get invocation => '${context.invokedAs} create <folder> [options]';

  @override
  Future<int> run() async {
    final arg = singleArgument('the folder to create');
    final dir = context.resolve(arg);
    final target = Directory(dir);
    final names = ProjectNames(
      dir.split('/').last,
      title: argResults!.option('title'),
    );
    final problem = PackageNames.idProblem(names.name);
    if (problem != null) {
      throw UsageFailure(
        '"${names.name}" can\'t be a Dart package name: $problem',
      );
    }
    final titleProblem = ProjectNames.titleProblem(names.title);
    if (titleProblem != null) throw UsageFailure('--title: $titleProblem');
    if (target.existsSync() && target.listSync().isNotEmpty) {
      throw CommandFailure('$dir already exists and is not empty.');
    }
    final template = argResults!.option('template');
    if (template != null && PackageNames.idProblem(template) != null) {
      throw UsageFailure('"$template" is not a template id.');
    }

    final set = ToolSet.current;
    final kind = argResults!.option('kind');
    final pluginName = kind == null ? null : set.kinds[kind];
    if (kind == null || pluginName == null) {
      throw const UsageFailure('create needs a --kind.');
    }
    final tools = [
      for (final name in {'just_core_cli', pluginName})
        set[name] ?? (throw StateError('The ${set.id} set has no $name.')),
    ];

    final locals = argResults!.multiOption('local');
    final localDirs = [for (final local in locals) context.resolve(local)];
    final List<Checkout> checkouts;
    try {
      checkouts = DevLinks.scanAll([for (final d in localDirs) Directory(d)]);
    } on DevLinkClash catch (e) {
      throw CommandFailure('$e');
    }
    if (locals.isNotEmpty && checkouts.isEmpty) {
      throw CommandFailure('No just_* packages in ${locals.join(', ')}.');
    }
    // The Flutter the kind's plugin pins its projects to, read before the
    // plugin is fetched: from its checkout, or the package server's copy of
    // its pubspec. Then that SDK — installed when the user says so — makes
    // the project from the start.
    final pin = await _pinOf(pluginName, tools.last, checkouts);
    // Found from the new folder's parent: a project the run is in mustn't
    // lend its own Flutter.
    final parent = Directory(dir).parent.path;
    final sdk = pin == null
        ? await SdkLocator.find(parent, environment: context.environment)
        : await pinnedFlutter(
            context,
            output,
            yes: yes,
            root: parent,
            version: pin,
            pinnedBy: pluginName,
          );
    if (sdk == null) {
      throw const CommandFailure(
        'Flutter was not found. Install it, put it on the PATH, or set '
        'FLUTTER_ROOT.',
      );
    }

    final existed = target.existsSync();
    final HookRun hook;
    try {
      final project = await _flutterCreate(
        sdk,
        dir,
        names,
        set,
        tools,
        localDirs,
        checkouts,
        pin,
      );
      if (pin == null) _pinAfterPubGet(project, pluginName, sdk);
      final plugin = _kindPlugin(project, pluginName, kind);
      hook = await output.group('Making the $kind with $pluginName', () async {
        final run = await runHook(
          this,
          plugin,
          plugin.manifest.hooks['create']!,
          project: project,
          // Each value joined to its option, so a value that looks like one
          // (`--title --json`) stays a value.
          extra: [
            '--title=${names.title}',
            '--org=${argResults!.option('org')!}',
            '--platforms=${argResults!.option('platforms')!}',
            if (template != null) '--template=$template',
            for (final s in argResults!.multiOption('source')) '--source=$s',
            for (final d in localDirs) '--local=$d',
            // Only when given: without it the hook may still ask, in a
            // terminal, whether to trust a plugin it calls.
            if (yes) '--yes',
          ],
        );
        if (!run.ok) {
          throw CommandFailure(
            '$pluginName (`create` hook) failed (exit code ${run.exitCode}).',
          );
        }
        return run;
      });
      if (JustProject(dir).readProjectFile().flutter != null) {
        _editorSettings(project);
      }
    } on Object {
      // Nothing half-made is left behind: the folder this run made goes,
      // or — when it was there already, empty — what was made in it. What
      // can't go (a file in use) is named, and the run's own failure is
      // the one reported.
      if (target.existsSync()) {
        output.info('Removing the half-made project in $dir.');
        try {
          if (existed) {
            for (final e in target.listSync()) {
              e.deleteSync(recursive: true);
            }
          } else {
            target.deleteSync(recursive: true);
          }
        } on FileSystemException catch (e) {
          output.warn(
            'Could not remove all of the half-made project in $dir '
            '(${e.path ?? dir}: ${e.osError?.message ?? e.message}): '
            'delete it by hand.',
          );
        }
      }
      rethrow;
    }
    final style = output.style;
    output
      ..result = {
        'path': dir,
        'name': names.name,
        'title': names.title,
        'kind': kind,
        'template': template,
        'set': set.id,
        'flutter': JustProject(dir).readProjectFile().flutter,
        'linked': [for (final c in checkouts) c.name],
        pluginName: hook.toJson(),
      }
      ..line()
      ..line(
        style.colors
            ? '${style.green('✓')} Created ${style.bold(names.title)} in '
                  '$dir.'
            : 'Created ${names.title} in $dir.',
      )
      ..line('  ${style.cyan('cd ${names.name}')}');
    return 0;
  }

  /// The Flutter version [plugin] — the kind's, at [tool]'s constraint —
  /// pins its projects to (`just: flutter:` in its pubspec): from its
  /// checkout among [checkouts], else the package server's copy of its
  /// pubspec. Null when it pins none, or the server can't be reached —
  /// said with a warning; it is read again once pub has fetched it
  /// ([_pinAfterPubGet]).
  Future<String?> _pinOf(
    String plugin,
    SetPackage tool,
    List<Checkout> checkouts,
  ) async {
    for (final c in checkouts) {
      if (c.name == plugin) {
        return _exact(PluginFlutterPin.inFolder(c.path), plugin);
      }
    }
    try {
      final found = await PluginFlutterPin.onServer(
        HttpFetcher(userAgent: 'just_core_cli/${context.version}'),
        plugin,
        tool.versions,
        environment: context.environment,
      );
      return _exact(found.flutter, plugin);
    } on FetchException catch (e) {
      output.warn(
        'Could not read which Flutter $plugin needs (${e.message}); it is '
        'read again once the packages are fetched.',
      );
      return null;
    }
  }

  /// [pin] when it names one Flutter version; else null, with a warning.
  String? _exact(String? pin, String plugin) {
    if (pin == null) return null;
    if (SdkLocator.isExactVersion(pin)) return pin.trim();
    output.warn(
      '$plugin pins Flutter "$pin", which is not one version: left out.',
    );
    return null;
  }

  /// The pin of [plugin] as pub fetched it into [project], written into
  /// its `just.json`, when it couldn't be read before — with a warning when
  /// [sdk], which made the project, is another version.
  void _pinAfterPubGet(JustProject project, String plugin, FlutterSdk sdk) {
    final pin = _exact(
      PluginFlutterPin.resolvedIn(project.root, plugin),
      plugin,
    );
    if (pin == null) return;
    project.writeProjectFile(project.readProjectFile().copyWith(flutter: pin));
    if (!sdk.isVersion(pin)) {
      output.warn(
        'The project was made with Flutter '
        '${sdk.flutterVersion ?? '(version unknown)'}, but $plugin pins $pin '
        '(now in just.json). Run `${context.invokedAs} sdk install $pin`, '
        'then `${context.invokedAs} flutter pub get` in the project.',
      );
    }
  }

  /// Points VS Code's Dart extension at the project's pinned Flutter, on
  /// any machine: it asks `just sdk path` ([_sdkCommandKey] in
  /// `.vscode/settings.json`), and [_sdkPathKey] is cleared there, since
  /// the extension tries that one first. Settings already there are kept; a
  /// file that isn't plain JSON is left alone, with a warning.
  void _editorSettings(JustProject project) {
    final file = project.file('.vscode/settings.json');
    final command = {
      'executable': editorExecutable(context.invokedAs),
      'args': ['sdk', 'path'],
    };
    var settings = <String, Object?>{};
    if (file.existsSync()) {
      try {
        final json = jsonDecode(file.readAsStringSync());
        if (json is! Map<String, Object?>) throw const FormatException();
        settings = json;
      } on FormatException {
        output.warn(
          'Left .vscode/settings.json as it is (it is not plain JSON). Add '
          '"$_sdkCommandKey": ${jsonEncode(command)} and "$_sdkPathKey": '
          'null for VS Code to use the pinned Flutter.',
        );
        return;
      }
    }
    final before = settings.length;
    settings.putIfAbsent(_sdkPathKey, () => null);
    settings.putIfAbsent(_sdkCommandKey, () => command);
    if (settings.length == before) return;
    writeTextAtomic(
      file,
      '${const JsonEncoder.withIndent('  ').convert(settings)}\n',
    );
  }

  /// What VS Code's Dart extension starts to run [tool] (`just` or `ju`):
  /// on Windows, the batch file `dart pub global activate` makes, by its
  /// full name. The extension starts a `.bat` only when it is named so; a
  /// bare `just` finds only an `.exe` (another program's, at best).
  @visibleForTesting
  static String editorExecutable(String tool, {bool? windows}) =>
      (windows ?? Platform.isWindows) ? '$tool.bat' : tool;

  /// The Dart extension's setting that finds Flutter by running a command.
  static const _sdkCommandKey = 'dart.getFlutterSdkCommand';

  /// The Dart extension's Flutter SDK folder. It is tried before
  /// [_sdkCommandKey], so one in the user's settings would win over the
  /// pinned Flutter: `null` in the project's settings clears it there.
  static const _sdkPathKey = 'dart.flutterSdkPath';

  /// `flutter create`, then `just.json`, the [tools] as dev dependencies,
  /// the links to [checkouts] (in [localDirs]) and `pub get`: a project the
  /// kind's plugin can run in.
  Future<JustProject> _flutterCreate(
    FlutterSdk sdk,
    String dir,
    ProjectNames names,
    ToolSet set,
    List<SetPackage> tools,
    List<String> localDirs,
    List<Checkout> checkouts,
    String? pin,
  ) async {
    final quiet = output.json;
    await output.step(
      'Creating the Flutter project',
      (collect) => _must(
        'flutter create',
        context.launcher.run(
          sdk.flutter,
          [
            'create',
            '--empty',
            '--project-name',
            names.name,
            '--org',
            argResults!.option('org')!,
            '--platforms',
            argResults!.option('platforms')!,
            dir,
          ],
          toStderr: quiet,
          collect: collect,
        ),
      ),
    );

    final project = JustProject(dir);
    project.writeProjectFile(
      JustProjectFile(title: names.title, set: set.id, flutter: pin),
    );
    // Plain entries, as a person writes them: the kind's plugin keeps them
    // in the pubspec it writes, and `just upgrade` moves them on.
    var pubspec =
        project.readText(JustProject.pubspec) ?? 'name: ${names.name}\n';
    for (final p in tools) {
      if (p.source != PackageSource.hosted && checkouts.isEmpty) {
        throw StateError(
          '${p.name} does not come from pub.dev in the ${set.id} set, so '
          '`just create` can\'t add it as a tool.',
        );
      }
      pubspec = PubspecConstraints.add(
        pubspec,
        'dev_dependencies',
        p.name,
        p.constraint,
      );
    }
    writeTextAtomic(project.file(JustProject.pubspec), pubspec);
    final gitignore = project.file('.gitignore');
    writeTextAtomic(
      gitignore,
      GitIgnores.withDefaults(
        gitignore.existsSync() ? gitignore.readAsStringSync() : '',
      ),
    );
    if (checkouts.isNotEmpty) {
      output.info(
        'Linking ${checkouts.length} packages in ${localDirs.join(', ')}…',
      );
      writeTextAtomic(
        project.file(JustProject.overrides),
        DevLinks.overridesText(project, checkouts),
      );
    }

    await output.step(
      'Getting packages',
      (collect) => _must(
        'flutter pub get',
        context.launcher.run(
          sdk.flutter,
          ['pub', 'get'],
          workingDirectory: dir,
          toStderr: quiet,
          collect: collect,
        ),
      ),
    );
    return project;
  }

  /// The kind's plugin [name] in the new [project], with its `create` hook,
  /// once it may run ([mayRunPlugin]): trusted, or allowed when asked —
  /// saved in the new project's `just.json`.
  Plugin _kindPlugin(JustProject project, String name, String kind) {
    final plugin = PluginFinder.inProject(
      project,
    ).where((p) => p.package == name).firstOrNull;
    if (plugin == null) {
      throw CommandFailure(
        'The new project has no $name after pub get, so the $kind could not '
        'be made.',
      );
    }
    final hook = plugin.manifest.hooks['create'];
    if (hook == null) {
      throw CommandFailure(
        '$name has no `create` hook in its ${PluginManifest.fileName}, so '
        'the $kind could not be made.',
      );
    }
    if (!mayRunPlugin(this, plugin, adds: hook, project: project)) {
      throw CommandFailure(
        '$name was not allowed to run, so the $kind was not made. Run '
        '`${context.invokedAs} create` in a terminal, without --yes, to be '
        'asked.',
      );
    }
    return plugin;
  }

  static Future<void> _must(String what, Future<int> run) async {
    final code = await run;
    if (code != 0) throw CommandFailure('$what failed (exit code $code).');
  }
}

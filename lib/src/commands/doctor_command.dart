/// `just doctor`: what is wrong with a project's setup, and how to fix it.
library;

import 'dart:io';

import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/plugins/plugin_command.dart';
import '../cli/plugins/plugin_discovery.dart';
import '../cli/project_pin.dart';
import '../fetch/plugin_flutter_pin.dart';
import '../foundation/core_cli_version.dart';
import '../foundation/json_fields.dart';
import '../foundation/paths.dart';
import '../foundation/version.dart';
import '../manifests/package_set.dart';
import '../manifests/plugin_manifest.dart';
import '../manifests/pubspec_editor.dart';
import '../project/just_project.dart';
import '../project/path_entries.dart';
import '../project/pub/flutter_sdk.dart';
import '../project/pub/overrides_target.dart';
import '../project/pub/package_config.dart';
import '../reporting/finding.dart';
import '../scaffold/git_ignores.dart';
import 'hook_run.dart';

/// `just doctor`: the tool, the SDKs and the project's package versions,
/// then each installed plugin's own checks (its `doctor` hook), for those
/// that may run ([trustedHooks]).
@internal
final class DoctorCommand extends JustCommand {
  @override
  String get name => 'doctor';

  @override
  String get description =>
      "Check the project's setup: Flutter, the tools' versions, the links "
      "to checkouts, then each installed plugin's own checks.";

  @override
  Future<int> run() async {
    final project = context.project;
    final findings = <Finding>[
      for (final f in _path()) f.inSection('Tools'),
      if (project != null)
        for (final f in await _project(project)) f.inSection('Project'),
      for (final f in _plugins()) f.inSection('Plugins'),
    ];
    final named = context.projectOverride;
    if (project == null && named != null) {
      // Asked to check a project that isn't there: a typo is a failure.
      findings.add(
        Finding(
          Severity.problem,
          'No pubspec.yaml in $named (--project): it is not a project, so '
          'only the tool itself was checked.',
          fix: "Pass the folder that holds the project's pubspec.yaml.",
        ),
      );
    } else if (project == null) {
      findings.add(
        const Finding(
          Severity.warning,
          'Not in a project: only the tool itself was checked.',
        ),
      );
    }
    var code = output.findings(findings) ? 1 : 0;
    // What plugins check for themselves. With --json, each one's own
    // document goes in the result, under its package name.
    final plugins = <String, Object?>{};
    // Which plugins may run is in just.json: unreadable, it is a finding
    // above, and the plugins' checks wait until it is fixed.
    final readable = project != null && _readable(project);
    if (project != null && !readable) {
      output.warn(
        "The plugins' checks were skipped: ${JustProject.projectFile} can't "
        'be read.',
      );
    }
    if (project != null && readable) {
      for (final (plugin, hook) in trustedHooks(this, project, 'doctor')) {
        output.info('${plugin.package}: ${context.invokedAs} $hook');
        final run = await runHook(this, plugin, hook);
        if (!run.ok) code = 1;
        plugins[plugin.package] = run.toJson();
        final result = Finding(
          run.ok ? Severity.ok : Severity.problem,
          '${plugin.package}: `$hook` ${run.ok ? 'passed' : 'failed'}.',
          section: 'Plugins',
        );
        findings.add(result);
        output.findings([result]);
      }
    }
    output.result = {
      'findings': [for (final f in findings) f.toJson()],
      ...plugins,
    };
    final problems = findings.where((f) => f.severity == Severity.problem);
    final warnings = findings.where((f) => f.severity == Severity.warning);
    if (code == 0 && problems.isEmpty) {
      output.line(
        '\n${output.style.colors ? '${output.style.green('✓')} ' : ''}'
        'No problems found'
        '${warnings.isEmpty ? '' : ' (${_count(warnings.length, 'warning')})'}.',
      );
    } else {
      final style = output.style;
      output.line(
        '\n${style.red(_count(problems.length, 'problem'))}'
        '${warnings.isEmpty ? '' : ', ${style.yellow(_count(warnings.length, 'warning'))}'}.',
      );
    }
    return code;
  }

  static String _count(int n, String what) => '$n $what${n == 1 ? '' : 's'}';

  /// What the project's Flutter pin (`flutter` in `just.json`) says about
  /// [sdk], the Flutter `just` runs here.
  List<Finding> _flutter(JustProject project, FlutterSdk? sdk) {
    final out = <Finding>[];
    final env = context.environment;
    final pin = SdkLocator.pinOf(project.root);
    String? declared;
    try {
      declared = project.readProjectFile().flutter;
    } on JsonFormatException {
      // Said with the tool set's finding.
    }
    final install =
        '`${context.invokedAs} sdk install${pin == null ? '' : ' $pin'}`';
    if (declared != null && pin == null) {
      out.add(
        Finding(
          Severity.warning,
          '"flutter" in ${JustProject.projectFile} is "$declared", not one '
          'Flutter version: it is ignored.',
          fix: 'Set it to an exact version, such as 3.47.9.',
        ),
      );
    }
    if (sdk == null) {
      out.add(
        Finding(
          Severity.problem,
          pin == null
              ? 'Flutter was not found.'
              : 'Flutter was not found (the project pins $pin).',
          fix: pin == null
              ? 'Install it, put it on the PATH, or set FLUTTER_ROOT.'
              : 'Run $install.',
        ),
      );
      return out;
    }
    final version = sdk.flutterVersion;
    final dart = sdk.dartVersion;
    final where = '${sdk.root}${dart == null ? '' : ', with Dart $dart'}';
    if (pin == null) {
      // The floors are the plugins' to check: they know what they need.
      out.add(
        Finding(
          Severity.ok,
          'Flutter ${version ?? '(version unknown)'} at $where.',
        ),
      );
    } else if (sdk.isVersion(pin)) {
      out.add(
        Finding(Severity.ok, 'Flutter $pin, as the project pins, at $where.'),
      );
    } else {
      out.add(
        Finding(
          Severity.problem,
          'The project pins Flutter $pin, which is not installed: Flutter '
          '${version ?? '(version unknown)'} at ${sdk.root} is used instead.',
          fix: 'Run $install.',
        ),
      );
    }
    if (pin == null) return out;
    final fetched = PackageConfig.read(project.root)?.flutterVersion;
    if (fetched != null && fetched != pin) {
      out.add(
        Finding(
          Severity.warning,
          'The packages were fetched with Flutter $fetched, not the pinned '
          '$pin.',
          fix: 'Run `${context.invokedAs} flutter pub get`.',
        ),
      );
    }
    for (final o in SdkLocator.others(environment: env)) {
      if (o.source != 'PATH') continue;
      final onPath = o.sdk.flutterVersion;
      if (onPath == null || onPath == pin) continue;
      out.add(
        Finding(
          Severity.warning,
          '`flutter` on the PATH is Flutter $onPath, not the pinned $pin: '
          'plain `flutter` commands skip the pin.',
          fix: 'Use `${context.invokedAs} flutter …` in this project.',
        ),
      );
    }
    for (final plugin in ToolSet.current.kinds.values) {
      final theirs = PluginFlutterPin.resolvedIn(project.root, plugin);
      if (theirs == null || theirs.trim() == pin) continue;
      out.add(
        Finding(
          Severity.warning,
          '$plugin now pins Flutter ${theirs.trim()}; the project pins $pin.',
          fix: '`${context.invokedAs} upgrade` moves the project to it.',
        ),
      );
    }
    return out;
  }

  /// Which `just` the PATH finds.
  List<Finding> _path() {
    final names = Platform.isWindows
        ? const ['just.exe', 'just.bat', 'just.cmd']
        : const ['just'];
    for (final dir in pathEntries(context.environment)) {
      for (final n in names) {
        final f = File('$dir/$n');
        if (!f.existsSync()) continue;
        if (_isOurs(f)) {
          return [Finding(Severity.ok, '`just` on the PATH is this tool.')];
        }
        return [
          Finding(
            Severity.warning,
            '`just` on the PATH is another program (${normalPath(f.path)}).',
            fix: 'Use `ju`: the same tool under a second name.',
          ),
        ];
      }
    }
    return const [];
  }

  /// The plugins' broken manifests and command-name clashes.
  List<Finding> _plugins() {
    final problems = <String>[];
    discoverPluginCommands(
      context,
      taken: {
        for (final e in justRunner.commands.entries)
          if (e.value is! PluginCommand) e.key,
      },
      problems: problems,
    );
    return [
      for (final p in problems)
        Finding(
          Severity.warning,
          p,
          // A manifest that can't be read, or a command-name clash.
          fix: p.contains(PluginManifest.fileName)
              ? "The plugin's ${PluginManifest.fileName} can't be used: it "
                    "isn't UTF-8 or valid JSON, or needs a newer just. Fix "
                    'or reinstall the package, or upgrade just.'
              : 'Remove the package, or ask its author to rename the '
                    'command.',
        ),
    ];
  }

  /// Whether [f], a `just` on the PATH, is this tool: the running program,
  /// one in the same folder (a release's `just` beside its `ju`), one with a
  /// `ju` beside it (as the install scripts lay them out), or pub's launcher
  /// script for just_core_cli.
  static bool _isOurs(File f) {
    final path = normalPath(f.absolute.path);
    final self = normalPath(Platform.resolvedExecutable);
    if (samePath(path, self)) return true;
    final folder = path.substring(0, path.lastIndexOf('/'));
    final selfName = self.split('/').last.toLowerCase().replaceAll('.exe', '');
    if ((selfName == 'just' || selfName == 'ju') &&
        samePath(folder, self.substring(0, self.lastIndexOf('/')))) {
      return true;
    }
    final ext = Platform.isWindows ? '.exe' : '';
    if (f.lengthSync() > 64 * 1024) {
      return File('$folder/ju$ext').existsSync();
    }
    try {
      // pub's launcher script names the package it runs.
      return f.readAsStringSync().contains('just_core_cli');
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  Future<List<Finding>> _project(JustProject project) async {
    final out = <Finding>[];
    var set = ToolSet.current;
    try {
      set = _setOf(project);
    } on JsonFormatException catch (e) {
      out.add(
        Finding(
          Severity.problem,
          '$e',
          fix:
              'Fix ${JustProject.projectFile}, or remove it to start from the '
              'defaults.',
        ),
      );
    }
    final sdk = await SdkLocator.find(
      project.root,
      environment: context.environment,
    );

    // The SDKs, and the version the project pins.
    out.addAll([
      for (final f in _flutter(project, sdk)) f.inSection('Flutter'),
    ]);

    // What pub resolved.
    final config = PackageConfig.read(project.root);
    if (config == null) {
      out.add(
        const Finding(
          Severity.problem,
          "The project's packages have not been fetched.",
          fix: 'Run `flutter pub get`.',
        ),
      );
      return [...out, ...await _files(project)];
    }
    final versions = <String, Version>{
      for (final p in config.packages.values) p.name: ?p.version,
    };

    // The tool itself.
    final pinned = versions['just_core_cli'];
    if (!ProjectPin.declares(project)) {
      out.add(
        Finding(
          Severity.warning,
          'The project does not pin just_core_cli.',
          fix:
              'Add `just_core_cli: ${set['just_core_cli']?.constraint ?? '^$justCoreCliVersion'}` to '
              'dev_dependencies, so everyone runs the same just on it.',
        ),
      );
    } else if (pinned != null) {
      out.add(
        Finding(
          Severity.ok,
          'The project pins just_core_cli $pinned.',
          section: 'Tools',
        ),
      );
    }

    // The tools, against the tool set.
    for (final p in set.packages) {
      final v = versions[p.name];
      if (v == null) continue;
      if (!p.versions.allows(v)) {
        out.add(
          Finding(
            Severity.warning,
            '${p.name} is $v; the ${set.id} tool set has ${p.constraint}.',
            fix: '`${context.invokedAs} upgrade` moves the project to its set.',
            section: 'Tools',
          ),
        );
      }
    }

    // Constraints a path override hides: fine here, broken in a clone.
    for (final p in config.packages.values) {
      if (!p.name.startsWith('just_')) continue;
      final pubspec = File('${p.rootPath}/pubspec.yaml');
      if (!pubspec.existsSync()) continue;
      for (final dep in _justConstraints(pubspec.readAsStringSync()).entries) {
        final have = versions[dep.key];
        final want = VersionConstraint.tryParse(dep.value);
        if (have == null || want == null || want.allows(have)) continue;
        out.add(
          Finding(
            Severity.problem,
            '${p.name} asks for ${dep.key} ${dep.value}, but $have is what '
            'resolves (an override hides it).',
            fix:
                'Fix the constraint in ${p.name}, or the version in '
                '${dep.key}: a project without the override will not resolve.',
          ),
        );
      }
    }
    return [...out, ...await _files(project)];
  }

  /// The project's files: its links to checkouts ignored by git, as git
  /// itself says (any pattern, a parent folder's `.gitignore`), or as the
  /// project's `.gitignore` says where git can't tell.
  Future<List<Finding>> _files(JustProject project) async {
    final out = <Finding>[];
    final missing = [
      for (final f in GitIgnores.links)
        if (!await OverridesTarget.isGitIgnored(project, f)) f,
    ];
    if (missing.isNotEmpty) {
      out.add(
        Finding(
          Severity.warning,
          '.gitignore does not ignore ${missing.join(', ')}, which holds '
          "this machine's paths.",
          fix: 'Add it to .gitignore.',
        ),
      );
    }

    return out;
  }

  static bool _readable(JustProject project) {
    try {
      project.readProjectFile();
      return true;
    } on JsonFormatException {
      return false;
    }
  }

  ToolSet _setOf(JustProject project) {
    final id = project.readProjectFile().set;
    return (id == null ? null : ToolSet.named(id)) ?? ToolSet.current;
  }

  /// The `just_*` dependencies [pubspec] declares with a version
  /// constraint (on one line, or as a `version:`), from `dependencies` and
  /// `dev_dependencies`: read as [PubspecEditor] reads them — any indent,
  /// quotes taken off, a trailing comment left out.
  static Map<String, String> _justConstraints(String pubspec) {
    final editor = PubspecEditor.parse(pubspec, marker: ManagedBlock.devLinks);
    return {
      for (final s in const ['dependencies', 'dev_dependencies'])
        for (final e in {...editor.unmanaged(s), ...editor.managed(s)}.entries)
          if (e.key.startsWith('just_'))
            if (e.value case HostedDependency(:final constraint))
              e.key: constraint,
    };
  }
}

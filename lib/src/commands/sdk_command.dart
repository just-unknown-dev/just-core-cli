/// `just sdk`: the Flutter SDKs `just` installs for the versions projects
/// pin.
library;

import 'dart:io';

import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/flutter_choice.dart';
import '../cli/progress.dart';
import '../project/changes/file_lock.dart';
import '../project/pub/flutter_sdk.dart';
import '../project/sdk_settings.dart';
import '../project/user_paths.dart';
import '../reporting/command_failures.dart';

/// `just sdk list|install|remove|path`.
@internal
final class SdkCommand extends JustCommand {
  /// The command and its subcommands.
  SdkCommand() {
    addSubcommand(_SdkList());
    addSubcommand(_SdkInstall());
    addSubcommand(_SdkRemove());
    addSubcommand(_SdkPath());
  }

  @override
  String get name => 'sdk';

  @override
  String get description =>
      'The Flutter SDKs just installs for the version a project pins '
      '("flutter" in just.json), in ~/.just/flutter.';
}

/// The Flutter version the command's arguments name, or the project's pin;
/// null when neither does.
String? _versionFor(JustCommand command) {
  final rest = command.rest;
  if (rest.length > 1) {
    throw UsageFailure('${command.name} takes one Flutter version.');
  }
  final version = rest.firstOrNull ?? _pin(command);
  if (version != null && !SdkLocator.isExactVersion(version)) {
    throw UsageFailure(
      '"$version" is not a Flutter version: name one exactly, like 3.47.9.',
    );
  }
  return version;
}

String? _pin(JustCommand command) {
  final project = command.context.project;
  return project == null ? null : SdkLocator.pinOf(project.root);
}

/// [path] as the system writes it: with `\` on Windows.
String _native(String path) =>
    Platform.isWindows ? path.replaceAll('/', r'\') : path;

/// `just sdk list`.
final class _SdkList extends JustCommand {
  @override
  String get name => 'list';

  @override
  String get description =>
      'List the Flutter SDKs just installed, and the others it can use.';

  @override
  Future<int> run() async {
    final env = context.environment;
    final dir = UserPaths.flutterDir(environment: env);
    final pin = _pin(this);
    final style = output.style;
    final installed = <Map<String, Object?>>[];
    if (dir != null && Directory(dir).existsSync()) {
      for (final d in Directory(dir).listSync().whereType<Directory>()) {
        final version = d.path.replaceAll(r'\', '/').split('/').last;
        if (version.startsWith('.') || version == 'downloads') continue;
        final sdk = FlutterSdk(d.path);
        if (!sdk.exists) continue;
        installed.add({
          'version': version,
          'path': sdk.root,
          'finished': sdk.isFinished,
          'bytes': await _size(d),
          'pinned': version == pin,
        });
      }
      installed.sort((a, b) => '${a['version']}'.compareTo('${b['version']}'));
    }
    final others = [
      for (final o in SdkLocator.others(environment: env))
        {
          'version': o.sdk.flutterVersion,
          'path': o.sdk.root,
          'source': o.source,
        },
    ];
    output.result = {
      'folder': dir,
      'pin': pin,
      'installed': installed,
      'others': others,
    };
    output.line(
      style.bold('Installed by just') +
          style.dim(' (${dir == null ? 'no home folder' : _native(dir)})'),
    );
    if (installed.isEmpty) output.line('  none');
    for (final s in installed) {
      output.line(
        '  ${'${s['version']}'.padRight(10)} '
        '${formatBytes(s['bytes']! as int).padLeft(8)}'
        '${s['finished'] == true ? '' : style.yellow('  (unfinished)')}'
        '${s['pinned'] == true ? style.green('  ← this project') : ''}',
      );
    }
    if (others.isNotEmpty) {
      output
        ..line()
        ..line(style.bold('Found elsewhere'));
      for (final o in others) {
        final version = o['version'] ?? '?';
        final path = _native(o['path']!);
        final mine = pin != null && version == pin;
        output.line(
          '  ${version.padRight(10)} $path  '
          '${style.dim('(${o['source']})')}'
          '${mine ? style.green('  ← this project') : ''}',
        );
      }
    }
    if (pin != null &&
        !installed.any((s) => s['pinned'] == true && s['finished'] == true) &&
        !others.any((o) => o['version'] == pin)) {
      output
        ..line()
        ..line(
          'This project pins Flutter $pin, which is not here: '
          '`${context.invokedAs} sdk install` installs it.',
        );
    }
    return 0;
  }

  static Future<int> _size(Directory dir) async {
    var total = 0;
    try {
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is File) total += await e.length();
      }
    } on FileSystemException {
      // A file that went away: the total is a little short.
    }
    return total;
  }
}

/// `just sdk install [version]`.
final class _SdkInstall extends JustCommand {
  @override
  String get name => 'install';

  @override
  String get description =>
      'Install a Flutter version — by default the one the project pins — '
      'from Flutter\'s own downloads.';

  @override
  String get invocation => '${context.invokedAs} sdk install [<version>]';

  @override
  Future<int> run() async {
    final env = context.environment;
    final version =
        _versionFor(this) ??
        (throw const UsageFailure(
          'Name a Flutter version (just sdk install 3.47.9), or run this in '
          'a project that pins one.',
        ));
    final there = SdkLocator.installed(
      version,
      projectRoot: context.project?.root,
      environment: env,
    );
    final sdk = there ?? await installFlutter(context, output, version);
    if (there != null) {
      final settings = SdkSettings.read(environment: env);
      if (settings.declined.contains(version)) {
        settings.allowing(version).write(environment: env);
      }
    }
    final style = output.style;
    output
      ..result = {'version': version, 'path': sdk.root, 'new': there == null}
      ..line(
        '${style.colors ? '${style.green('✓')} ' : ''}Flutter $version '
        '${there == null ? 'is installed' : 'is already'} in '
        '${_native(sdk.root)}.',
      );
    return 0;
  }
}

/// `just sdk remove <version>`.
final class _SdkRemove extends JustCommand {
  @override
  String get name => 'remove';

  @override
  String get description => 'Remove a Flutter version just installed.';

  @override
  String get invocation => '${context.invokedAs} sdk remove <version>';

  @override
  Future<int> run() async {
    final version = singleArgument('a Flutter version');
    final dir =
        UserPaths.flutterDir(environment: context.environment) ??
        (throw const CommandFailure('There is no home folder.'));
    final target = Directory('$dir/$version');
    if (!FlutterSdk(target.path).exists) {
      throw CommandFailure(
        'just has no Flutter $version in ${_native(dir)}. '
        '(`${context.invokedAs} sdk list` lists what it has.)',
      );
    }
    if (_pin(this) == version) {
      output.warn(
        'This project pins Flutter $version: commands here will ask to '
        'install it again.',
      );
    }
    if (!confirm('Remove Flutter $version (${_native(target.path)})?')) {
      throw const CommandFailure('Nothing was removed.');
    }
    final lock = FileLock.tryAcquire(File('$dir/.lock'));
    if (lock == null) {
      throw const CommandFailure(
        'A Flutter SDK is being installed right now: try again when that '
        'is done.',
      );
    }
    try {
      await target.delete(recursive: true);
    } on FileSystemException catch (e) {
      throw CommandFailure(
        'Could not remove all of ${_native(target.path)} '
        '(${e.osError?.message ?? e.message}): a program may be using it. '
        'Close editors and running apps, then try again.',
      );
    } finally {
      lock.release();
    }
    output
      ..result = {'version': version, 'path': target.path}
      ..line('Removed Flutter $version.');
    return 0;
  }
}

/// `just sdk path [version]`: the SDK's folder and nothing else, for
/// editors (VS Code's `dart.getFlutterSdkCommand`) and scripts. It never
/// asks or installs: an SDK that isn't there is an error.
final class _SdkPath extends JustCommand {
  @override
  String get name => 'path';

  @override
  String get description =>
      "Print the folder of the project's Flutter SDK (the version it pins), "
      'for editors and scripts.';

  @override
  String get invocation => '${context.invokedAs} sdk path [<version>]';

  @override
  Future<int> run() async {
    final env = context.environment;
    final version = _versionFor(this);
    final root = context.project?.root ?? context.workingDirectory;
    final sdk = version == null
        ? SdkLocator.locate(root, environment: env)
        : SdkLocator.installed(version, projectRoot: root, environment: env);
    if (sdk == null) {
      throw CommandFailure(
        version == null
            ? 'Flutter was not found.'
            : 'Flutter $version is not installed: '
                  '`${context.invokedAs} sdk install $version` installs it.',
      );
    }
    output
      ..result = {'version': sdk.flutterVersion, 'path': sdk.root}
      ..line(_native(sdk.root));
    return 0;
  }
}

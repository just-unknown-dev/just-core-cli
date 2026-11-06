/// Finding the Flutter SDK a project uses.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../foundation/json_fields.dart';
import '../../foundation/version.dart';
import '../../manifests/project_file.dart';
import '../path_entries.dart';
import '../user_paths.dart';
import '../windows/windows_batch.dart';
import 'package_config.dart';
import 'process_tree.dart';

/// A Flutter SDK on this machine.
final class FlutterSdk {
  /// The SDK in [root] (the folder holding `bin/flutter`).
  FlutterSdk(String root) : root = root.replaceAll(r'\', '/');

  /// The SDK folder, with `/` between parts.
  final String root;

  /// The Dart executable the SDK ships.
  String get dart =>
      '$root/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}';

  /// The `flutter` launcher.
  String get flutter => '$root/bin/flutter${Platform.isWindows ? '.bat' : ''}';

  /// Whether it looks like an SDK: its launcher exists.
  bool get exists => File(flutter).existsSync();

  /// The file in an SDK `just` is still installing: there until its first
  /// run passed. An SDK holding it isn't used.
  static const installingMarker = '.just_installing';

  /// Whether its install has finished: it holds no [installingMarker].
  bool get isFinished => !File('$root/$installingMarker').existsSync();

  /// Its Flutter version: from `bin/cache/flutter.version.json` (newer
  /// SDKs), else the old `version` file; null when neither can be read.
  String? get flutterVersion {
    final json = File('$root/bin/cache/flutter.version.json');
    try {
      if (json.existsSync()) {
        final v = jsonDecode(json.readAsStringSync());
        final framework = v is Map ? v['frameworkVersion'] : null;
        if (framework is String) return framework;
      }
    } on FormatException {
      // Fall back to the version file.
    } on FileSystemException {
      // Fall back to the version file.
    }
    return _firstWord('$root/version');
  }

  /// The version of the Dart SDK it ships (`bin/cache/dart-sdk/version`);
  /// null when it can't be read.
  String? get dartVersion => _firstWord('$root/bin/cache/dart-sdk/version');

  /// Whether this is Flutter [version]: by [flutterVersion], or — for an
  /// SDK that was never run, so has no version file yet — by its folder's
  /// name, as just and fvm name the SDKs they keep (`…/3.47.9`).
  bool isVersion(String version) {
    final known = flutterVersion;
    if (known != null) return known == version;
    return root.split('/').where((p) => p.isNotEmpty).lastOrNull == version;
  }

  static String? _firstWord(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      final word = f.readAsStringSync().trim().split(RegExp(r'\s')).first;
      return word.isEmpty ? null : word;
    } on FileSystemException {
      return null;
    }
  }
}

/// Finds the Flutter SDK a project uses.
abstract final class SdkLocator {
  /// The SDK for [projectRoot], trying in order: [configured] (a setting);
  /// when the project pins a Flutter version ([pinOf]), an SDK of exactly
  /// that version ([installed]); then the `FLUTTER_ROOT` environment
  /// variable, the SDK that last ran pub (`flutterRoot` in
  /// package_config.json), and `flutter` on the `PATH` where it is a link
  /// into an SDK — whatever their version. Null when none is found. It
  /// never starts a program; [find] also asks a launcher outside an SDK (a
  /// snap's, a version manager's shim), and [locate] then reuses its
  /// answer. Setting `FLUTTER_ROOT` to the SDK's folder always works.
  static FlutterSdk? locate(
    String projectRoot, {
    String? configured,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    if (configured != null && configured.isNotEmpty) {
      final sdk = FlutterSdk(configured);
      if (sdk.exists) return sdk;
    }
    if (pinOf(projectRoot) case final pin?) {
      final exact = installed(pin, projectRoot: projectRoot, environment: env);
      if (exact != null) return exact;
    }
    final candidates = [
      env['FLUTTER_ROOT'],
      PackageConfig.read(projectRoot)?.flutterRoot,
      _fromPath(env),
      for (final l in _launchers(env).take(1)) _asked[l],
    ];
    for (final c in candidates) {
      if (c == null || c.isEmpty) continue;
      final sdk = FlutterSdk(c);
      if (sdk.exists) return sdk;
    }
    return null;
  }

  /// The Flutter version [projectRoot] pins — `flutter` in its `just.json`
  /// — when it names one exactly (`3.47.9`); null when it pins none, or its
  /// `just.json` can't be read (the command that reads it next says why).
  static String? pinOf(String projectRoot) {
    final file = File('$projectRoot/just.json');
    try {
      if (!file.existsSync()) return null;
      final pin = JustProjectFile.parse(file.readAsStringSync()).flutter;
      return pin != null && isExactVersion(pin) ? pin : null;
    } on JsonFormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// Whether [version] names one Flutter version (`3.47.9`,
  /// `3.48.0-0.1.pre`), not a channel or a range.
  static bool isExactVersion(String version) =>
      Version.tryParse(version.trim()) != null;

  /// An SDK of Flutter [version] on this machine, or null. Looks in the
  /// folder `just` installs SDKs in ([UserPaths.flutterDir]), then
  /// `FLUTTER_ROOT`, the SDK that last ran pub in [projectRoot], `flutter`
  /// on the `PATH`, and the SDKs fvm keeps (`$FVM_CACHE_PATH/versions` or
  /// `~/fvm/versions`; only read, never written).
  static FlutterSdk? installed(
    String version, {
    String? projectRoot,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final own = UserPaths.flutterDir(environment: env);
    final candidates = [
      if (own != null) '$own/$version',
      env['FLUTTER_ROOT'],
      if (projectRoot != null) PackageConfig.read(projectRoot)?.flutterRoot,
      _fromPath(env),
      for (final fvm in _fvmFolders(env)) '$fvm/versions/$version',
    ];
    for (final c in candidates) {
      if (c == null || c.isEmpty) continue;
      final sdk = FlutterSdk(c);
      if (sdk.exists && sdk.isFinished && sdk.isVersion(version)) return sdk;
    }
    return null;
  }

  /// The Flutter SDKs on this machine besides the ones `just` installed:
  /// `FLUTTER_ROOT`'s, the one `flutter` on the `PATH` is, and fvm's —
  /// each once, with where it was found.
  static List<({FlutterSdk sdk, String source})> others({
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final found = <String, ({FlutterSdk sdk, String source})>{};
    void add(String? root, String source) {
      if (root == null || root.isEmpty) return;
      final sdk = FlutterSdk(root);
      if (!sdk.exists || found.containsKey(sdk.root)) return;
      found[sdk.root] = (sdk: sdk, source: source);
    }

    add(env['FLUTTER_ROOT'], 'FLUTTER_ROOT');
    add(_fromPath(env), 'PATH');
    for (final fvm in _fvmFolders(env)) {
      final versions = Directory('$fvm/versions');
      try {
        if (!versions.existsSync()) continue;
        for (final d in versions.listSync().whereType<Directory>()) {
          add(d.path, 'fvm');
        }
      } on FileSystemException {
        // An fvm folder that can't be read: nothing found there.
      }
    }
    return found.values.toList();
  }

  /// Where fvm keeps its SDKs: `FVM_CACHE_PATH`, else `~/fvm`.
  static List<String> _fvmFolders(Map<String, String> env) {
    final set = env['FVM_CACHE_PATH']?.trim() ?? '';
    if (set.isNotEmpty) return [set];
    final home = UserPaths.home(environment: env);
    return [if (home != null) '$home/fvm'];
  }

  /// [locate], and when that finds nothing, the SDK the first `flutter` on
  /// the `PATH` says it runs (`flutterRoot` from `flutter --version
  /// --machine`): how a snap's launcher, or a version manager's shim, is
  /// found. The launcher gets [timeout] (a first run can set its SDK up
  /// for minutes); then it is stopped, with what it started, and taken as
  /// not knowing. Its answer is kept for the rest of this process.
  static Future<FlutterSdk?> find(
    String projectRoot, {
    String? configured,
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final env = environment ?? Platform.environment;
    final found = locate(projectRoot, configured: configured, environment: env);
    if (found != null) return found;
    final launcher = _launchers(env).firstOrNull;
    if (launcher == null || _asked.containsKey(launcher)) return null;
    final root = _asked[launcher] = await _askLauncher(launcher, env, timeout);
    return root != null && FlutterSdk(root).exists ? FlutterSdk(root) : null;
  }

  /// Each launcher asked in this process → the SDK it named (null: none).
  static final Map<String, String?> _asked = {};

  /// The SDK [launcher] says it runs, or null when it can't say within
  /// [timeout].
  static Future<String?> _askLauncher(
    String launcher,
    Map<String, String> env,
    Duration timeout,
  ) async {
    final Process process;
    try {
      process = await Process.start(
        launcher,
        ['--version', '--machine'],
        environment: env,
        runInShell: runsThroughCmd(launcher),
      );
    } on Object {
      return null;
    }
    final out = StringBuffer();
    final read = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach(out.write);
    process.stderr.drain<void>().ignore();
    final int code;
    try {
      code = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      read.ignore();
      stopProcessTree(process);
      return null;
    }
    // A child that keeps its output open doesn't keep this waiting.
    await read.timeout(outputDrainTime, onTimeout: () {});
    if (code != 0) return null;
    try {
      final text = '$out';
      final start = text.indexOf('{');
      if (start < 0) return null;
      final json = jsonDecode(text.substring(start));
      final root = json is Map ? json['flutterRoot'] : null;
      return root is String ? root : null;
    } on FormatException {
      return null;
    }
  }

  /// Every `flutter` launcher on the PATH, in order.
  static Iterable<String> _launchers(Map<String, String> env) sync* {
    final launcher = Platform.isWindows ? 'flutter.bat' : 'flutter';
    for (final dir in pathEntries(env)) {
      final file = File('$dir/$launcher');
      if (file.existsSync()) yield file.path;
    }
  }

  static String? _fromPath(Map<String, String> env) {
    final launcher = Platform.isWindows ? 'flutter.bat' : 'flutter';
    for (final dir in pathEntries(env)) {
      final file = File('$dir/$launcher');
      if (!file.existsSync()) continue;
      // Homebrew and the like put a link to the launcher on the PATH: the
      // SDK is where it leads.
      var real = file.path;
      try {
        if (FileSystemEntity.isLinkSync(file.path)) {
          real = file.resolveSymbolicLinksSync();
        }
      } on FileSystemException {
        // Kept as found.
      }
      // <sdk>/bin/flutter → <sdk>; a launcher outside an SDK (a version
      // manager's shim) is passed over.
      final root = File(real).parent.parent.path;
      if (FlutterSdk(root).exists) return root;
    }
    return null;
  }
}

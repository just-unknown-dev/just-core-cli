/// Finding the Flutter SDK a project uses.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../path_entries.dart';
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
  /// The SDK for [projectRoot], trying in order: [configured] (a setting),
  /// the `FLUTTER_ROOT` environment variable, the SDK that last ran pub
  /// (`flutterRoot` in package_config.json), and `flutter` on the `PATH`
  /// where it is a link into an SDK. Null when none is found. It never
  /// starts a program; [find] also asks a launcher outside an SDK (a
  /// snap's, a version manager's shim), and [locate] then reuses its
  /// answer. Setting `FLUTTER_ROOT` to the SDK's folder always works.
  static FlutterSdk? locate(
    String projectRoot, {
    String? configured,
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    final candidates = [
      configured,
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

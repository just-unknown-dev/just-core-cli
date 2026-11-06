/// Running `pub get` from inside a running app.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../windows/windows_batch.dart';
import 'flutter_sdk.dart';
import 'process_tree.dart';

/// What a `pub get` run printed, and whether it worked.
final class PubResult {
  /// A run that exited with [exitCode].
  const PubResult(this.exitCode, this.stdout, this.stderr, {this.command = ''});

  /// The exit code; 0 is success.
  final int exitCode;

  /// What it printed.
  final String stdout;

  /// What it printed as errors.
  final String stderr;

  /// The command, for the log.
  final String command;

  /// Whether it succeeded.
  bool get ok => exitCode == 0;

  /// The lines worth showing a user: pub's errors, else its last lines.
  String get summary {
    final lines = [
      ...LineSplitter.split(stderr),
      ...LineSplitter.split(stdout),
    ].where((l) => l.trim().isNotEmpty).toList();
    final failing = lines.where(
      (l) =>
          l.contains('Because') ||
          l.contains('version solving failed') ||
          l.startsWith('Error') ||
          l.contains('Could not'),
    );
    final pick = failing.isNotEmpty ? failing.toList() : lines;
    return pick.skip(pick.length > 12 ? pick.length - 12 : 0).join('\n');
  }
}

/// Runs `pub get` for a project. Tests use a fake.
abstract interface class PubRunner {
  /// Resolves [projectRoot]'s dependencies. [offline] uses only the cache
  /// (as rollbacks do).
  Future<PubResult> get(String projectRoot, {bool offline = false});
}

/// Runs the SDK's own `dart pub get`, which needs no Flutter tool lock — so
/// it works while `flutter run` holds one — and falls back to
/// `flutter pub get`.
final class ProcessPubRunner implements PubRunner {
  /// A runner using [sdk], giving up after [timeout].
  ProcessPubRunner(this.sdk, {this.timeout = const Duration(minutes: 5)});

  /// The SDK to run.
  final FlutterSdk sdk;

  /// How long one run may take.
  final Duration timeout;

  @override
  Future<PubResult> get(String projectRoot, {bool offline = false}) async {
    final args = ['pub', 'get', if (offline) '--offline'];
    final env = {
      'FLUTTER_ROOT': sdk.root.replaceAll('/', Platform.pathSeparator),
    };
    if (File(sdk.dart).existsSync()) {
      final result = await _run(sdk.dart, args, projectRoot, env);
      if (result.exitCode != _couldNotStart) return result;
    }
    // flutter.bat runs through cmd.exe, which would read some characters
    // in its path as commands.
    final problem = batchArgumentProblem(sdk.flutter, args);
    if (problem != null) {
      return PubResult(
        _couldNotStart,
        '',
        problem,
        command: '${sdk.flutter} ${args.join(' ')}',
      );
    }
    return _run(sdk.flutter, args, projectRoot, env);
  }

  static const int _couldNotStart = -1;

  static const Utf8Decoder _decoder = Utf8Decoder(allowMalformed: true);

  Future<PubResult> _run(
    String exe,
    List<String> args,
    String dir,
    Map<String, String> env,
  ) async {
    final command = '$exe ${args.join(' ')}';
    final Process process;
    try {
      process = await Process.start(
        exe,
        args,
        workingDirectory: dir,
        environment: env,
        runInShell: runsThroughCmd(exe),
      );
    } on ProcessException catch (e) {
      return PubResult(_couldNotStart, '', e.message, command: command);
    }
    final out = StringBuffer();
    final err = StringBuffer();
    final done = Future.wait([
      // Text that isn't UTF-8 (cmd.exe speaks the console's code page) is
      // shown with replacement characters rather than failing the run.
      process.stdout.transform(_decoder).forEach(out.write),
      process.stderr.transform(_decoder).forEach(err.write),
    ]);
    try {
      final code = await process.exitCode.timeout(timeout);
      // A child that keeps the output open (a daemon pub started) doesn't
      // keep the run waiting once pub itself is done.
      await done.timeout(outputDrainTime, onTimeout: () => const []);
      return PubResult(code, '$out', '$err', command: command);
    } on TimeoutException {
      done.ignore();
      stopProcessTree(process);
      return PubResult(
        124,
        '$out',
        '$err\npub get took longer than ${timeout.inMinutes} minutes and was '
            'stopped.',
        command: command,
      );
    }
  }
}

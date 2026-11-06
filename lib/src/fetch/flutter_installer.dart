/// Installing a Flutter SDK from Flutter's own archives into the folder
/// `just` keeps SDKs in.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../foundation/cancel_token.dart';
import '../project/changes/file_lock.dart';
import '../project/file_writes.dart';
import '../project/pub/flutter_sdk.dart';
import '../project/user_paths.dart';
import '../project/windows/windows_batch.dart';
import '../reporting/command_failures.dart';
import 'byte_range.dart';
import 'flutter_releases.dart';
import 'http_fetcher.dart';

/// Runs one step of an install, called a title, and returns what it
/// returns; it gets a sink for the step's programs' output, or null to let
/// them print (as `Output.step` does).
@internal
typedef InstallStep =
    Future<T> Function<T>(
      String title,
      Future<T> Function(StringSink? collect) body,
    );

/// Starts a progress display for a transfer called a title: how to move it
/// on, and how to end it.
@internal
typedef InstallProgress =
    ({ByteProgress update, void Function() done, void Function() fail})
    Function(String title);

/// Runs [executable] with [arguments] in [workingDirectory], what it prints
/// going to [collect] (or this process's terminal when null), and returns
/// its exit code.
@internal
typedef InstallRun =
    Future<int> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
      StringSink? collect,
    });

/// Installs Flutter SDKs into [UserPaths.flutterDir]: `~/.just/flutter/<v>`.
///
/// One install at a time on a machine (a lock in that folder). The archive
/// comes from Flutter's own releases ([FlutterReleases]), checked against
/// their SHA-256, and resumes when a download was cut short. It is
/// unpacked with the system's `tar` beside the SDKs, moved into place, and
/// run once (`flutter --version`) to finish setting up. Until that run
/// passes, the SDK holds a marker ([FlutterSdk.installingMarker]) and isn't used, so a
/// crash never leaves an SDK that looks finished: the next install picks
/// up where it stopped.
@internal
final class FlutterInstaller {
  /// An installer fetching with [fetcher], in [environment] (this
  /// process's when null), starting programs with [run] (real processes
  /// when null).
  FlutterInstaller({
    required this.fetcher,
    Map<String, String>? environment,
    InstallRun? run,
  }) : environment = environment ?? Platform.environment,
       _run = run ?? _runProcess;

  /// What downloads.
  final HttpFetcher fetcher;

  /// The environment: where SDKs go, the mirror, the proxy.
  final Map<String, String> environment;

  final InstallRun _run;

  /// The folder SDKs are installed in; throws a [CommandFailure] when there
  /// is none, or it won't work for Flutter.
  String folder() {
    final dir = UserPaths.flutterDir(environment: environment);
    if (dir == null) {
      throw CommandFailure(
        'There is no home folder to install Flutter in. Set '
        '${UserPaths.flutterDirVariable} to a folder for Flutter SDKs.',
      );
    }
    if (Platform.isWindows && dir.contains(' ')) {
      throw CommandFailure(
        'Flutter does not work from a folder with a space in its path '
        '($dir). Set ${UserPaths.flutterDirVariable} to a folder without '
        'spaces, such as C:\\flutter-sdks.',
      );
    }
    return dir;
  }

  /// The SDK of Flutter [version] this installer put in place, when it is
  /// finished; null otherwise.
  FlutterSdk? installed(String version) {
    final dir = UserPaths.flutterDir(environment: environment);
    if (dir == null) return null;
    final sdk = FlutterSdk('$dir/$version');
    return sdk.exists && sdk.isFinished ? sdk : null;
  }

  /// Installs Flutter [version] and returns it. [step] and [progress] show
  /// how it goes; [onWait] is told once when another install holds the
  /// folder. Throws a [CommandFailure] saying what to do when it can't be
  /// done; a [FetchException] when the download fails.
  Future<FlutterSdk> install(
    String version, {
    required InstallStep step,
    required InstallProgress progress,
    void Function(String message)? onWait,
    CancelToken? cancel,
  }) async {
    final dir = folder();
    Directory(dir).createSync(recursive: true);
    final lock = await _lock(dir, onWait);
    try {
      final done = installed(version);
      if (done != null) return done;
      final sdk = FlutterSdk('$dir/$version');
      final archives = '$dir/downloads';
      if (!sdk.exists) {
        final release = await step(
          'Looking up Flutter $version',
          (_) =>
              FlutterReleases.find(fetcher, version, environment: environment),
        );
        if (release == null) {
          throw CommandFailure(
            'Flutter publishes no $version download for this system '
            '(${Platform.operatingSystem}, '
            '${FlutterReleases.thisArch ?? 'this CPU'}). Install Flutter '
            '$version yourself (git clone --branch $version '
            'https://github.com/flutter/flutter.git) and set FLUTTER_ROOT, '
            'or put its bin folder on the PATH: just finds it.',
          );
        }
        final archive = File('$archives/${release.fileName}');
        await _download(release, archive, version, progress, cancel);
        await step(
          'Unpacking Flutter $version',
          (collect) => _unpack(archive, sdk, collect),
        );
      }
      await step(
        'Setting up Flutter $version',
        (collect) => _setUp(sdk, version, collect),
      );
      _deleteQuietly(Directory(archives));
      return sdk;
    } finally {
      lock.release();
    }
  }

  /// Takes the install lock in [dir], waiting while another install holds
  /// it.
  Future<FileLock> _lock(String dir, void Function(String)? onWait) async {
    final file = File('$dir/.lock');
    var told = false;
    while (true) {
      final lock = FileLock.tryAcquire(file, what: 'the Flutter install lock');
      if (lock != null) return lock;
      if (!told) {
        told = true;
        onWait?.call(
          'Another just is installing a Flutter SDK; waiting for it to '
          'finish (its lock is ${file.path}).',
        );
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _download(
    FlutterRelease release,
    File archive,
    String version,
    InstallProgress progress,
    CancelToken? cancel,
  ) async {
    // The lists give no sizes: the first byte's Content-Range does, which
    // also lets a cut-short download resume.
    int? size;
    try {
      final first = await fetcher.get(
        release.url,
        range: ByteRange(0, 0),
        cancel: cancel,
      );
      size = first.range?.total;
    } on FetchException catch (e) {
      // A server without ranges sends the whole file instead: that is
      // fine, just not resumable.
      if (e.statusCode != HttpStatus.ok) rethrow;
    }
    final bar = progress('Downloading Flutter $version');
    try {
      await fetcher.download(
        release.url,
        archive,
        size: size,
        sha256: release.sha256,
        onProgress: bar.update,
        cancel: cancel,
      );
      bar.done();
    } catch (_) {
      bar.fail();
      rethrow;
    }
  }

  /// Unpacks [archive] (Flutter's zip or tar.xz, which holds one `flutter`
  /// folder) as [sdk], marked [FlutterSdk.installingMarker] until [_setUp] passes.
  Future<void> _unpack(File archive, FlutterSdk sdk, StringSink? out) async {
    final parent = Directory(sdk.root).parent.path;
    final staging = Directory(
      '$parent/.staging-$pid-${DateTime.now().microsecondsSinceEpoch}',
    )..createSync(recursive: true);
    try {
      final code = await _run(_tar(), [
        '-xf',
        archive.path,
        '-C',
        staging.path,
      ], collect: out);
      if (code != 0) {
        throw CommandFailure(
          'Could not unpack ${archive.path} (tar exit code $code).'
          '${Platform.isLinux ? ' Linux archives are .tar.xz: install xz '
                    '(xz-utils) if tar could not run it.' : ''}',
        );
      }
      final unpacked = Directory('${staging.path}/flutter');
      if (!unpacked.existsSync()) {
        throw CommandFailure(
          'The Flutter archive ${archive.path} held no flutter folder.',
        );
      }
      File(
        '${unpacked.path}/${FlutterSdk.installingMarker}',
      ).writeAsStringSync('');
      final target = Directory(sdk.root);
      if (target.existsSync()) target.deleteSync(recursive: true);
      await _renameWithPatience(unpacked, target.path);
    } finally {
      _deleteQuietly(staging);
    }
  }

  /// Runs [sdk] once — `flutter --version --machine` — so it fetches what
  /// it needs, and checks it is [version]; then it is finished.
  Future<void> _setUp(FlutterSdk sdk, String version, StringSink? out) async {
    // Its version document is no news to anyone: kept out of sight.
    final code = await _run(sdk.flutter, [
      '--version',
      '--machine',
    ], collect: out ?? StringBuffer());
    if (code != 0) {
      throw CommandFailure(
        'Flutter $version in ${sdk.root} did not start (exit code $code). '
        'Run "${sdk.flutter} --version" to see why, or remove the folder '
        'and install it again.',
      );
    }
    if (!sdk.isVersion(version)) {
      throw CommandFailure(
        'The SDK in ${sdk.root} says it is Flutter '
        '${sdk.flutterVersion ?? '(unknown)'}, not $version. Remove the '
        'folder and install it again.',
      );
    }
    File('${sdk.root}/${FlutterSdk.installingMarker}').deleteSync();
  }

  /// [from] renamed to [to], retrying for a while: right after an unpack,
  /// a virus scanner may still hold files in it on Windows.
  static Future<void> _renameWithPatience(Directory from, String to) async {
    for (var attempt = 1; ; attempt++) {
      try {
        retryOnLock(() => from.renameSync(to));
        return;
      } on FileSystemException {
        if (attempt >= 10) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
  }

  /// The system's `tar`, which unpacks zip and tar.xz alike: Windows' own
  /// (another tar on the PATH, Git's, can't read a zip).
  static String _tar() {
    if (Platform.isWindows) {
      final root = Platform.environment['SystemRoot'] ?? r'C:\Windows';
      return '$root\\System32\\tar.exe';
    }
    if (Platform.isMacOS) return '/usr/bin/tar';
    return 'tar';
  }

  static void _deleteQuietly(FileSystemEntity entity) {
    try {
      if (entity.existsSync()) entity.deleteSync(recursive: true);
    } on FileSystemException {
      // Left behind: harmless, and the next install clears it.
    }
  }

  static Future<int> _runProcess(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    StringSink? collect,
  }) async {
    final problem = batchArgumentProblem(executable, arguments);
    if (problem != null) throw CommandFailure(problem);
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      runInShell: runsThroughCmd(executable),
      mode: collect == null
          ? ProcessStartMode.inheritStdio
          : ProcessStartMode.normal,
    );
    if (collect != null) {
      await process.stdin.close();
      await Future.wait([
        for (final stream in [process.stdout, process.stderr])
          stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .forEach(collect.write),
      ]);
    }
    return process.exitCode;
  }
}

// HttpFetcher.download against a local server, and FlutterInstaller with a
// fake tar and a fake Flutter.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:just_core_cli/fetch.dart';
import 'package:just_core_cli/just_core_cli.dart' show CommandFailure;
import 'package:just_core_cli/project.dart';
import 'package:just_core_cli/src/fetch/flutter_installer.dart';
import 'package:just_core_cli/src/fetch/flutter_releases.dart';
import 'package:test/test.dart';

void main() {
  late HttpServer server;
  late Directory tmp;
  late String root;
  late String base;
  final fetcher = HttpFetcher(userAgent: 'just_core_cli tests');
  final file = List<int>.generate(100000, (i) => i * 7 % 251);
  final fileHash = Sha256.hexOf(file);
  final ranges = <String?>[];
  var archiveHits = 0;

  setUp(() async {
    ranges.clear();
    archiveHits = 0;
    tmp = Directory.systemTemp.createTempSync('just_install_');
    root = tmp.path.replaceAll(r'\', '/');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final r = request.response;
      final path = request.uri.path;
      final range = request.headers.value('range');
      if (path.endsWith('.json')) {
        r.write(
          jsonEncode({
            'base_url': 'https://storage.example/never-used',
            'releases': [
              {
                'version': '9.9.9',
                'channel': 'stable',
                'archive': 'stable/x/flutter_9.9.9.zip',
                'sha256': fileHash,
                'dart_sdk_arch': FlutterReleases.thisArch,
              },
            ],
          }),
        );
        await r.close();
        return;
      }
      if (path.endsWith('.zip')) archiveHits++;
      ranges.add(range);
      final ignoresRanges = path.startsWith('/whole');
      final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range ?? '');
      if (match != null && !ignoresRanges) {
        final start = int.parse(match.group(1)!);
        final end = int.parse(match.group(2)!);
        r.statusCode = HttpStatus.partialContent;
        r.headers.set('content-range', 'bytes $start-$end/${file.length}');
        r.contentLength = end - start + 1;
        r.add(file.sublist(start, end + 1));
      } else {
        r.contentLength = file.length;
        r.add(file);
      }
      await r.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  group('download', () {
    test('writes the file, checked', () async {
      final target = File('$root/out/file.zip');
      await fetcher.download(
        Uri.parse('$base/file.zip'),
        target,
        size: file.length,
        sha256: fileHash,
      );
      expect(target.readAsBytesSync(), file);
      expect(File('${target.path}.part').existsSync(), isFalse);
    });

    test('resumes a part, asking only for the rest', () async {
      final target = File('$root/file.zip');
      File('${target.path}.part').writeAsBytesSync(file.sublist(0, 40000));
      final seen = <int>[];
      await fetcher.download(
        Uri.parse('$base/file.zip'),
        target,
        size: file.length,
        sha256: fileHash,
        onProgress: (got, total) => seen.add(got),
      );
      expect(target.readAsBytesSync(), file);
      expect(ranges, ['bytes=40000-99999']);
      expect(seen.first, greaterThan(40000));
      expect(seen.last, file.length);
    });

    test('starts over when the server sends the whole file', () async {
      final target = File('$root/file.zip');
      File('${target.path}.part').writeAsBytesSync(List.filled(500, 1));
      await fetcher.download(
        Uri.parse('$base/whole/file.zip'),
        target,
        size: file.length,
        sha256: fileHash,
      );
      expect(target.readAsBytesSync(), file);
      expect(ranges, ['bytes=500-99999', null]);
    });

    test('refuses a file whose SHA-256 is wrong, and keeps nothing', () async {
      final target = File('$root/file.zip');
      await expectLater(
        fetcher.download(
          Uri.parse('$base/file.zip'),
          target,
          size: file.length,
          sha256: '0' * 64,
        ),
        throwsA(
          isA<FetchException>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );
      expect(target.existsSync(), isFalse);
      expect(File('${target.path}.part').existsSync(), isFalse);
    });
  });

  group('FlutterInstaller', () {
    late List<String> runs;
    var flutterExit = 0;

    Map<String, String> env() => {
      FlutterReleases.storageVariable: base,
      UserPaths.flutterDirVariable: '$root/sdks',
      'PATH': '',
    };

    FlutterInstaller installer() => FlutterInstaller(
      fetcher: fetcher,
      environment: env(),
      run: (exe, args, {workingDirectory, collect}) async {
        runs.add(exe.replaceAll(r'\', '/').split('/').last);
        if (args.first == '-xf') {
          // tar -xf <archive> -C <staging>: a flutter folder with a launcher.
          File(
            '${args[3]}/flutter/bin/flutter${Platform.isWindows ? '.bat' : ''}',
          ).createSync(recursive: true);
          return 0;
        }
        // flutter --version: the first run writes the version file.
        final sdk = File(exe).parent.parent.path;
        File('$sdk/bin/cache/flutter.version.json')
          ..createSync(recursive: true)
          ..writeAsStringSync('{"frameworkVersion": "9.9.9"}');
        return flutterExit;
      },
    );

    Future<FlutterSdk> install() => installer().install(
      '9.9.9',
      step: <T>(String title, Future<T> Function(StringSink?) body) =>
          body(null),
      progress: (title) => (update: (_, _) {}, done: () {}, fail: () {}),
    );

    setUp(() {
      runs = [];
      flutterExit = 0;
    });

    test('downloads, unpacks and sets up the SDK', () async {
      final sdk = await install();
      expect(sdk.root, '$root/sdks/9.9.9');
      expect(sdk.isFinished, isTrue);
      expect(sdk.isVersion('9.9.9'), isTrue);
      expect(Directory('$root/sdks/downloads').existsSync(), isFalse);
      expect(SdkLocator.installed('9.9.9', environment: env())?.root, sdk.root);
      expect(runs.first, anyOf('tar.exe', 'tar'));
    });

    test(
      'a setup that fails leaves no SDK to use, and goes on next time',
      () async {
        flutterExit = 1;
        await expectLater(install(), throwsA(isA<CommandFailure>()));
        expect(SdkLocator.installed('9.9.9', environment: env()), isNull);
        final hits = archiveHits;

        flutterExit = 0;
        final sdk = await install();
        expect(sdk.isFinished, isTrue);
        // Picked up where it stopped: no second download.
        expect(archiveHits, hits);
      },
    );

    test('an installed SDK is not installed again', () async {
      await install();
      runs.clear();
      await install();
      expect(runs, isEmpty);
    });
  });
}

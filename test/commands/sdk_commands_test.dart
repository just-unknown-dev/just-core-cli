// `just flutter`, `just dart` and `just sdk`, run through runJust.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:just_core_cli/just_core_cli.dart';
import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

/// Records what would run.
final class _Launcher implements Launcher {
  final runs = <({String exe, List<String> args, Map<String, String> env})>[];

  @override
  Future<int> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String> environment = const {},
    bool toStderr = false,
    StringSink? stdout,
    StringSink? collect,
  }) async {
    runs.add((exe: executable, args: arguments, env: environment));
    return 3;
  }
}

/// A fake Flutter SDK of [version] in [root].
FlutterSdk _sdk(String root, String version) {
  File(
    '$root/bin/flutter${Platform.isWindows ? '.bat' : ''}',
  ).createSync(recursive: true);
  File('$root/bin/cache/flutter.version.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode({'frameworkVersion': version}));
  return FlutterSdk(root);
}

void main() {
  late Directory tmp;
  late String root;
  late _Launcher launcher;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('just_sdk_');
    root = tmp.path.replaceAll(r'\', '/');
    launcher = _Launcher();
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<int> just(
    List<String> args, {
    String? cwd,
    Map<String, String> env = const {},
  }) => runJust(
    args,
    context: JustContext(
      workingDirectory: cwd ?? root,
      out: out,
      err: err,
      interactive: false,
      launcher: launcher,
      environment: {
        'USERPROFILE': '$root/home',
        'HOME': '$root/home',
        'JUST_CORE_CLI_CONFIG_DIR': '$root/config',
        'PUB_CACHE': '$root/pub-cache',
        'PATH': '',
        ...env,
      },
    ),
  );

  group('just flutter', () {
    test('passes every argument on, options included', () async {
      final sdk = _sdk('$root/flutter', '3.48.0');
      final code = await just(
        ['flutter', 'build', 'web', '--json', '--yes', '--project', 'x'],
        env: {'FLUTTER_ROOT': sdk.root},
      );
      expect(code, 3);
      expect(launcher.runs.single.exe, sdk.flutter);
      expect(launcher.runs.single.args, [
        'build',
        'web',
        '--json',
        '--yes',
        '--project',
        'x',
      ]);
      // Not a JSON run of just's own.
      expect('$out', isEmpty);
    });

    test("uses the version the project pins, before FLUTTER_ROOT's", () async {
      final other = _sdk('$root/flutter', '3.48.0');
      final pinned = _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      final game = Directory('$root/game')..createSync();
      File('${game.path}/pubspec.yaml').writeAsStringSync('name: game\n');
      File('${game.path}/just.json').writeAsStringSync('{"flutter": "3.47.9"}');
      await just(
        ['flutter', 'test'],
        cwd: game.path,
        env: {'FLUTTER_ROOT': other.root},
      );
      expect(launcher.runs.single.exe, pinned.flutter);
    });

    test('refuses to upgrade an SDK just installed for a pin', () async {
      final sdk = _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      final code = await just(
        ['flutter', 'upgrade'],
        env: {'FLUTTER_ROOT': sdk.root},
      );
      expect(code, 1);
      expect(launcher.runs, isEmpty);
      expect('$err', contains('which projects pin'));
    });

    test('just dart runs Dart, with its arguments', () async {
      final sdk = _sdk('$root/flutter', '3.48.0');
      await just(
        ['dart', 'pub', 'outdated', '--json'],
        env: {'FLUTTER_ROOT': sdk.root},
      );
      expect(launcher.runs.single.args, ['pub', 'outdated', '--json']);
      expect(launcher.runs.single.env['FLUTTER_ROOT'], sdk.root);
    });
  });

  group('just sdk', () {
    test('path prints the pinned SDK and nothing else', () async {
      final pinned = _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      final game = Directory('$root/game')..createSync();
      File('${game.path}/pubspec.yaml').writeAsStringSync('name: game\n');
      File('${game.path}/just.json').writeAsStringSync('{"flutter": "3.47.9"}');
      final code = await just(['sdk', 'path'], cwd: game.path);
      expect(code, 0);
      final native = Platform.isWindows
          ? pinned.root.replaceAll('/', r'\')
          : pinned.root;
      expect('$out', '$native\n');
    });

    test('path fails, printing nothing, when the pin is missing', () async {
      final game = Directory('$root/game')..createSync();
      File('${game.path}/pubspec.yaml').writeAsStringSync('name: game\n');
      File('${game.path}/just.json').writeAsStringSync('{"flutter": "3.47.9"}');
      final code = await just(['sdk', 'path'], cwd: game.path);
      expect(code, 1);
      expect('$out', isEmpty);
      expect('$err', contains('sdk install 3.47.9'));
    });

    test('list shows what just installed and what else there is', () async {
      _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      _sdk('$root/home/fvm/versions/3.47.6', '3.47.6');
      final code = await just(['sdk', 'list', '--json']);
      expect(code, 0);
      final result =
          (jsonDecode('$out') as Map<String, Object?>)['result']!
              as Map<String, Object?>;
      expect(
        (result['installed']! as List).single,
        containsPair('version', '3.47.9'),
      );
      expect((result['others']! as List).single, containsPair('source', 'fvm'));
    });

    test('remove deletes an SDK just installed', () async {
      final sdk = _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      final code = await just(['sdk', 'remove', '3.47.9', '--yes']);
      expect(code, 0);
      expect(Directory(sdk.root).existsSync(), isFalse);
    });

    test('install says when the version is already there', () async {
      _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
      final code = await just(['sdk', 'install', '3.47.9']);
      expect(code, 0);
      expect('$out', contains('is already in'));
    });
  });
}

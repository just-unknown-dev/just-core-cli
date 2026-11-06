@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

/// A fake Flutter SDK in [root]: its launcher, and its version file when
/// [version] is given (an SDK that never ran has none).
String _sdk(String root, {String? version}) {
  final launcher = File('$root/bin/flutter${Platform.isWindows ? '.bat' : ''}')
    ..createSync(recursive: true);
  launcher.writeAsStringSync('');
  if (version != null) {
    File('$root/bin/cache/flutter.version.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode({'frameworkVersion': version}));
  }
  return root.replaceAll(r'\', '/');
}

void main() {
  late Directory tmp;
  late String root;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pin');
    root = tmp.path.replaceAll(r'\', '/');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('just.json', () {
    test('keeps the pin, and what it does not know', () {
      final file = JustProjectFile.parse(
        '{"set": "2026.11", "flutter": "3.47.9", "mine": [1]}',
      );
      expect(file.flutter, '3.47.9');
      final again = JustProjectFile.parse(
        file.copyWith(flutter: '3.47.10').toText(),
      );
      expect(again.flutter, '3.47.10');
      expect(again.set, '2026.11');
      expect(again.extra, {
        'mine': [1],
      });
    });
  });

  group("a plugin's pubspec", () {
    test('pins Flutter under just:', () {
      expect(
        PubspecFields.flutterPin(
          'name: x\njust:\n  # The engine needs it.\n  flutter: 3.47.9 # pin\n'
          'dependencies:\n  flutter: any\n',
        ),
        '3.47.9',
      );
      expect(
        PubspecFields.flutterPin("just:\n  flutter: '3.47.9'\n"),
        '3.47.9',
      );
    });

    test('pins nothing without the block, or outside it', () {
      expect(PubspecFields.flutterPin('name: x\n'), isNull);
      expect(
        PubspecFields.flutterPin('just:\n  other: 1\nenv:\n  flutter: 3.0.0\n'),
        isNull,
      );
    });
  });

  group('SdkLocator', () {
    Map<String, String> env([Map<String, String> more = const {}]) => {
      'USERPROFILE': '$root/home',
      'HOME': '$root/home',
      'PATH': '',
      ...more,
    };

    void pin(String project, String? version) {
      Directory(project).createSync(recursive: true);
      File(
        '$project/just.json',
      ).writeAsStringSync(version == null ? '{}' : '{"flutter": "$version"}');
    }

    test('reads an exact pin only', () {
      pin('$root/game', '3.47.9');
      expect(SdkLocator.pinOf('$root/game'), '3.47.9');
      pin('$root/game', 'stable');
      expect(SdkLocator.pinOf('$root/game'), isNull);
      expect(SdkLocator.pinOf('$root/none'), isNull);
    });

    test("a pinned project gets its version before FLUTTER_ROOT's", () {
      pin('$root/game', '3.47.9');
      final other = _sdk('$root/other', version: '3.48.0');
      final own = _sdk('$root/home/.just/flutter/3.47.9', version: '3.47.9');
      final found = SdkLocator.locate(
        '$root/game',
        environment: env({'FLUTTER_ROOT': other}),
      );
      expect(found?.root, own);
    });

    test('without the pinned version, falls back to what is there', () {
      pin('$root/game', '3.47.9');
      final other = _sdk('$root/other', version: '3.48.0');
      final found = SdkLocator.locate(
        '$root/game',
        environment: env({'FLUTTER_ROOT': other}),
      );
      expect(found?.root, other);
      expect(found!.isVersion('3.47.9'), isFalse);
    });

    test("finds fvm's SDKs, even one that never ran", () {
      final fvm = _sdk('$root/home/fvm/versions/3.47.9');
      expect(SdkLocator.installed('3.47.9', environment: env())?.root, fvm);
      final cache = _sdk('$root/fvmcache/versions/3.47.9', version: '3.47.9');
      expect(
        SdkLocator.installed(
          '3.47.9',
          environment: env({'FVM_CACHE_PATH': '$root/fvmcache'}),
        )?.root,
        cache,
      );
    });

    test('JUST_CORE_CLI_FLUTTER_DIR moves where just keeps SDKs', () {
      final moved = _sdk('$root/sdks/3.47.9', version: '3.47.9');
      expect(
        UserPaths.flutterDir(
          environment: env({UserPaths.flutterDirVariable: '$root/sdks'}),
        ),
        '$root/sdks',
      );
      expect(
        SdkLocator.installed(
          '3.47.9',
          environment: env({UserPaths.flutterDirVariable: '$root/sdks'}),
        )?.root,
        moved,
      );
    });
  });

  group('SdkSettings', () {
    test('keeps answers, and keys it does not know', () {
      final environment = {'JUST_CORE_CLI_CONFIG_DIR': '$root/config'};
      File('$root/config/${SdkSettings.fileName}')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"mine": true}');
      final read = SdkSettings.read(environment: environment);
      expect(read.alwaysDownload, isFalse);
      expect(
        read.declining('3.47.9').always().write(environment: environment),
        isTrue,
      );
      final again = SdkSettings.read(environment: environment);
      expect(again.alwaysDownload, isTrue);
      expect(again.declined, ['3.47.9']);
      expect(again.extra, {'mine': true});
      expect(again.allowing('3.47.9').declined, isEmpty);
    });

    test('a broken file reads as the defaults', () {
      final environment = {'JUST_CORE_CLI_CONFIG_DIR': '$root/config'};
      File('$root/config/${SdkSettings.fileName}')
        ..createSync(recursive: true)
        ..writeAsStringSync('{not json');
      expect(SdkSettings.read(environment: environment).declined, isEmpty);
    });
  });
}

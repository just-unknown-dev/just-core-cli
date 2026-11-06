// The Flutter question: every row of what a pinned project gets.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:just_core_cli/just_core_cli.dart';
import 'package:just_core_cli/project.dart';
import 'package:just_core_cli/src/cli/flutter_choice.dart';
import 'package:test/test.dart';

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
  late String game;
  late FlutterSdk other;
  late List<String> installed;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('just_choice_');
    root = tmp.path.replaceAll(r'\', '/');
    game = '$root/game';
    Directory(game).createSync();
    File('$game/just.json').writeAsStringSync('{"flutter": "3.47.9"}');
    other = _sdk('$root/other', '3.48.0');
    installed = [];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, String> env([Map<String, String> more = const {}]) => {
    'USERPROFILE': '$root/home',
    'HOME': '$root/home',
    'JUST_CORE_CLI_CONFIG_DIR': '$root/config',
    'FLUTTER_ROOT': other.root,
    'PATH': '',
    ...more,
  };

  /// Runs the question with [answers] typed at a terminal (none: no
  /// terminal), returning the SDK and what was printed on stderr.
  Future<({FlutterSdk? sdk, String err})> choose({
    List<String>? answers,
    bool yes = false,
    Map<String, String> more = const {},
    JustContext? context,
  }) async {
    final err = StringBuffer();
    final ctx =
        context ??
        JustContext(
          workingDirectory: game,
          out: StringBuffer(),
          err: err,
          interactive: answers != null,
          readLine: () => answers!.removeAt(0),
          environment: env(more),
        );
    final sdk = await pinnedFlutter(
      ctx,
      Output(ctx, json: false),
      yes: yes,
      root: game,
      install: (v) async {
        installed.add(v);
        return _sdk('$root/home/.just/flutter/$v', v);
      },
    );
    return (sdk: sdk, err: ctx.err is StringBuffer ? '${ctx.err}' : '$err');
  }

  test('a pinned version on this machine is used without a word', () async {
    final pinned = _sdk('$root/home/.just/flutter/3.47.9', '3.47.9');
    final r = await choose(answers: []);
    expect(r.sdk?.root, pinned.root);
    expect(r.err, isEmpty);
    expect(installed, isEmpty);
  });

  test('no pin: whatever Flutter is found', () async {
    File('$game/just.json').writeAsStringSync('{}');
    final r = await choose(answers: []);
    expect(r.sdk?.root, other.root);
    expect(installed, isEmpty);
  });

  test('--yes installs it', () async {
    final r = await choose(yes: true);
    expect(installed, ['3.47.9']);
    expect(r.sdk!.isVersion('3.47.9'), isTrue);
  });

  test('"always" installs it, and is saved', () async {
    final r = await choose(answers: ['always']);
    expect(installed, ['3.47.9']);
    expect(r.err, contains('[Y/n/always]'));
    expect(SdkSettings.read(environment: env()).alwaysDownload, isTrue);
    // Next time, no question.
    installed.clear();
    Directory('$root/home').deleteSync(recursive: true);
    final again = await choose(answers: []);
    expect(installed, ['3.47.9']);
    expect(again.err, isNot(contains('[Y/n/always]')));
  });

  test('Enter means yes', () async {
    await choose(answers: ['']);
    expect(installed, ['3.47.9']);
  });

  test('no: warns, uses another, and is not asked again', () async {
    final r = await choose(answers: ['n']);
    expect(installed, isEmpty);
    expect(r.sdk?.root, other.root);
    expect(r.err, contains('Using Flutter 3.48.0 instead'));
    expect(r.err, contains('sdk install 3.47.9'));
    expect(SdkSettings.read(environment: env()).declined, ['3.47.9']);
    final again = await choose(answers: []);
    expect(again.err, isNot(contains('[Y/n/always]')));
    expect(again.err, contains('is not installed: using Flutter 3.48.0'));
  });

  test('no terminal: warns and goes on with another', () async {
    final r = await choose();
    expect(installed, isEmpty);
    expect(r.sdk?.root, other.root);
    expect(r.err, contains('pass --yes'));
  });

  test('a just started by one that asked already stays quiet', () async {
    final r = await choose(answers: [], more: {flutterCheckedVariable: '1'});
    expect(r.err, isEmpty);
    expect(r.sdk?.root, other.root);
    expect(installed, isEmpty);
  });

  test(
    'no other Flutter and no install: a failure that says what to do',
    () async {
      await expectLater(
        choose(more: {'FLUTTER_ROOT': ''}),
        throwsA(
          isA<CommandFailure>().having(
            (e) => e.message,
            'message',
            contains('sdk install 3.47.9'),
          ),
        ),
      );
    },
  );

  test('asked once per run', () async {
    final answers = ['n'];
    final err = StringBuffer();
    final ctx = JustContext(
      workingDirectory: game,
      out: StringBuffer(),
      err: err,
      interactive: true,
      readLine: () => answers.removeAt(0),
      environment: env(),
    );
    await choose(context: ctx);
    await choose(context: ctx);
    expect('$err'.split('[Y/n/always]').length, 2);
    expect(flutterChecked(ctx), isTrue);
  });
}

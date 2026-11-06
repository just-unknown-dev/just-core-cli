@TestOn('vm')
library;

import 'dart:io';

import 'package:just_core_cli/just_core_cli.dart';
import 'package:just_core_cli/src/cli/global_options.dart';
import 'package:test/test.dart';

/// An [Output] printing into buffers, in colour when [color].
({Output output, StringBuffer out, StringBuffer err}) _output({
  bool color = false,
  bool json = false,
  bool verbose = false,
  Map<String, String> environment = const {},
}) {
  final out = StringBuffer();
  final err = StringBuffer();
  final context = JustContext(
    workingDirectory: Directory.systemTemp.path,
    out: out,
    err: err,
    interactive: false,
    environment: environment,
    color: color,
  );
  return (
    output: Output(context, json: json, verbose: verbose),
    out: out,
    err: err,
  );
}

void main() {
  group('colour', () {
    test('a context printing into buffers is never coloured by default', () {
      final context = JustContext(
        out: StringBuffer(),
        err: StringBuffer(),
        environment: const {JustContext.colorVariable: 'always'},
      );
      expect(context.color, isFalse);
    });

    test('plain output is as it always was', () {
      final (:output, :out, :err) = _output();
      output
        ..warn('Careful.')
        ..findings(const [
          Finding(Severity.ok, 'Fine.'),
          Finding(Severity.warning, 'Hm.', fix: 'Do this.'),
          Finding(Severity.problem, 'Broken.'),
        ])
        ..failure('It failed.');
      expect('$out', 'ok Fine.\n ! Hm.\n     Do this.\n x Broken.\n');
      expect('$err', '! Careful.\nIt failed.\n');
    });

    test('in colour, marks are coloured and the text is the same', () {
      final (:output, :out, :err) = _output(color: true);
      output
        ..warn('Careful.')
        ..findings(const [
          Finding(Severity.ok, 'Fine.'),
          Finding(Severity.problem, 'Broken.', fix: 'Fix it.'),
        ])
        ..failure('It failed.');
      expect('$out', contains('\x1B['));
      expect(Style.strip('$out'), ' ✓ Fine.\n ✗ Broken.\n     → Fix it.\n');
      expect(Style.strip('$err'), '! Careful.\n✗ It failed.\n');
    });

    test('--json is plain even at a colour terminal', () {
      final (:output, :out, err: _) = _output(color: true, json: true);
      expect(output.style.colors, isFalse);
      output.finish(command: 'x', exitCode: 0);
      expect('$out', isNot(contains('\x1B[')));
    });
  });

  group('step', () {
    test('plain: says what it does, and runs it', () async {
      final (:output, out: _, :err) = _output();
      StringSink? given;
      final value = await output.step('Getting packages', (collect) async {
        given = collect;
        return 7;
      });
      expect(value, 7);
      expect(given, isNull);
      expect('$err', 'Getting packages…\n');
    });

    test('in colour: ends with a mark and the time', () async {
      final (:output, out: _, :err) = _output(color: true);
      StringSink? given;
      await output.step('Getting packages', (collect) async {
        given = collect;
      });
      expect(given, isNotNull);
      expect(Style.strip('$err'), matches(RegExp(r'✓ Getting packages  \d')));
    });

    test('in colour: a failure shows what its programs printed', () async {
      final (:output, out: _, :err) = _output(color: true);
      await expectLater(
        output.step('Getting packages', (collect) async {
          collect!.writeln('Resolving dependencies...');
          collect.writeln('Because x depends on y, version solving failed.');
          throw const CommandFailure('pub get failed.');
        }),
        throwsA(isA<CommandFailure>()),
      );
      final shown = Style.strip('$err');
      expect(shown, contains('✗ Getting packages'));
      expect(shown, contains('version solving failed.'));
    });

    test('in colour with --verbose: programs print as they go', () async {
      final (:output, out: _, err: _) = _output(color: true, verbose: true);
      StringSink? given;
      await output.step('Getting packages', (collect) async {
        given = collect;
      });
      expect(given, isNull);
    });

    test('a group indents what runs inside it, and only in colour', () async {
      final (:output, out: _, :err) = _output(color: true);
      await output.group('Making the game', () async {
        expect(output.context.indent, 2);
        output.info('inside');
      });
      expect(output.context.indent, 0);
      expect(Style.strip('$err'), contains('\n  inside\n'));

      final plain = _output();
      await plain.output.group('Making the game', () async {
        plain.output.info('inside');
      });
      expect('${plain.err}', 'Making the game…\ninside\n');
    });
  });

  group('progress', () {
    test('plain: a line at every tenth', () {
      final (:output, out: _, :err) = _output();
      final bar = output.progress('Downloading x');
      for (var i = 0; i <= 100; i += 5) {
        bar.update(i, 100);
      }
      bar.done('100 B');
      expect('$err', startsWith('Downloading x…\nDownloading x: 10% '));
      expect('$err', contains('Downloading x: 90% '));
      expect('$err', endsWith('Downloading x: done (100 B).\n'));
    });

    test('in colour: one line, ending with a mark', () {
      final (:output, out: _, :err) = _output(color: true);
      output.progress('Downloading x')
        ..update(50, 100)
        ..update(100, 100)
        ..done();
      expect(Style.strip('$err'), contains('✓ Downloading x  100 B in '));
    });
  });

  test('sizes and times read as a person reads them', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(1849 * 1024 * 1024), '1.8 GB');
    expect(formatDuration(const Duration(milliseconds: 2100)), '2.1s');
    expect(formatDuration(const Duration(seconds: 42)), '42s');
    expect(formatDuration(const Duration(seconds: 125)), '2m 05s');
  });

  group('ownArguments', () {
    const passThrough = {'flutter', 'dart'};

    test('stops at a pass-through command', () {
      expect(
        ownArguments(['--verbose', 'flutter', 'build', '--json'], passThrough),
        ['--verbose'],
      );
      expect(
        ownArguments(['--project', 'game', 'dart', '--yes'], passThrough),
        ['--project', 'game'],
      );
    });

    test("keeps any other command's arguments, up to --", () {
      expect(ownArguments(['doctor', '--json', '--', '--yes'], passThrough), [
        'doctor',
        '--json',
      ]);
    });
  });
}

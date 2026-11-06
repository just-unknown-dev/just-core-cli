/// How text is dressed: colours and marks at a terminal, plain otherwise.
library;

import 'finding.dart';

/// How `just` dresses what it prints.
///
/// [Style.plain] leaves every string as it is: what scripts, tests, pipes
/// and `--json` runs get, byte for byte what `just` printed before it had
/// colours. [Style.terminal] adds ANSI colours and the marks `✓ ! ✗`, for a
/// person at a terminal that shows them.
final class Style {
  const Style._(this.colors);

  /// No colours, and the plain marks `ok`, ` !` and ` x`.
  static const plain = Style._(false);

  /// Colours, and the marks `✓ ! ✗`.
  static const terminal = Style._(true);

  /// Whether this style adds colours and marks.
  final bool colors;

  /// [text] in bold.
  String bold(String text) => _wrap(text, 1, 22);

  /// [text] faint: times, paths, detail.
  String dim(String text) => _wrap(text, 2, 22);

  /// [text] in red: what failed.
  String red(String text) => _wrap(text, 31, 39);

  /// [text] in green: what passed.
  String green(String text) => _wrap(text, 32, 39);

  /// [text] in yellow: a warning.
  String yellow(String text) => _wrap(text, 33, 39);

  /// [text] in cyan: a heading or a command to run.
  String cyan(String text) => _wrap(text, 36, 39);

  /// The two-character mark before a finding of [severity]: `ok`, ` !` or
  /// ` x` plain ([Finding.mark]), a green ` ✓`, a yellow ` !` or a red ` ✗`
  /// in colour.
  String mark(Severity severity) => !colors
      ? Finding(severity, '').mark
      : switch (severity) {
          Severity.ok => ' ${green('✓')}',
          Severity.warning => ' ${yellow('!')}',
          Severity.problem => ' ${red('✗')}',
        };

  /// [text] without the colours a style added: what a person sees, to
  /// measure it.
  static String strip(String text) => text.replaceAll(_codes, '');

  static final _codes = RegExp('\x1B\\[[0-9;]*[A-Za-z]');

  String _wrap(String text, int on, int off) =>
      colors && text.isNotEmpty ? '\x1B[${on}m$text\x1B[${off}m' : text;
}

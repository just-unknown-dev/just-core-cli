/// How commands report: lines for a person, or one JSON document.
library;

import 'dart:async';
import 'dart:convert';

import '../reporting/finding.dart';
import '../reporting/style.dart';
import 'context.dart';
import 'live_line.dart';
import 'progress.dart';

/// What a command prints.
///
/// In text mode, [line]s go to the context's `out` as they come, and
/// [info] and [warn] to `err`. With `--json`, nothing reaches `out`
/// until the command ends; then the runner prints one document:
///
/// ```json
/// {"ok": true, "command": "dev link", "exitCode": 0, "result": {...},
///  "warnings": ["..."], "error": null}
/// ```
///
/// [info] and [warn] still go to `err`, so a script that reads `out` gets
/// only JSON, and a person watching still sees progress.
///
/// At a terminal that shows colours ([JustContext.color]), lines are
/// dressed in [style]: coloured marks, [step]s that tick and end with how
/// long they took, a [progress] bar. Everywhere else — pipes, scripts,
/// tests, `--json` — the text is plain, as it always was.
final class Output {
  /// Output for a run in [context], as JSON when [json].
  Output(this.context, {required this.json, this.verbose = false});

  /// Where it prints.
  final JustContext context;

  /// Whether the run ends with one JSON document instead of lines.
  final bool json;

  /// Whether [detail] messages are shown.
  final bool verbose;

  /// What the command found or did, for `--json`. Commands set it.
  Object? result;

  final List<String> _warnings = [];

  /// The live line up now (a step's or a progress bar's), interrupted by
  /// anything else printed.
  LiveLine? _live;

  /// The warnings so far.
  List<String> get warnings => List.unmodifiable(_warnings);

  /// How lines are dressed: [Style.terminal] at a terminal that shows
  /// colours, [Style.plain] otherwise and always with `--json`.
  Style get style => context.color && !json ? Style.terminal : Style.plain;

  /// A line of the command's result: the text a person reads, and what a
  /// script would parse were it not for `--json`. Dropped with `--json`,
  /// where [result] carries it instead.
  void line([String text = '']) {
    if (json) return;
    _breakLive();
    context.out.writeln(_pad(text));
  }

  /// Progress or a note for the person watching.
  void info(String text) {
    _breakLive();
    context.err.writeln(_pad(text));
  }

  /// Something the user should know, that didn't stop the command.
  void warn(String text) {
    _warnings.add(text);
    _breakLive();
    context.err.writeln(_pad('${style.yellow('!')} $text'));
  }

  /// The message of a run that failed: bare in plain text (a script reads
  /// it as it is), after a red `✗` at a terminal.
  void failure(String message) {
    _breakLive();
    context.err.writeln(
      style.colors ? _pad('${style.red('✗')} $message') : message,
    );
  }

  /// Prints [found] as `just doctor` does — a mark ([Style.mark]) and the
  /// message, the fix below it — and returns whether any is a
  /// [Severity.problem].
  ///
  /// At a terminal, findings with a [Finding.section] are grouped under
  /// its heading, sections in the order they first come.
  bool findings(Iterable<Finding> found) {
    var problem = false;
    var list = found.toList();
    if (style.colors && list.any((f) => f.section != null)) {
      final order = <String?>[];
      for (final f in list) {
        if (!order.contains(f.section)) order.add(f.section);
      }
      list = [for (final s in order) ...list.where((f) => f.section == s)];
    }
    String? heading;
    for (final f in list) {
      if (style.colors && f.section != null && f.section != heading) {
        heading = f.section;
        line(style.bold(heading!));
      }
      line('${style.mark(f.severity)} ${f.message}');
      if (f.fix != null) {
        line(
          style.colors ? '     ${style.dim('→')} ${f.fix}' : '     ${f.fix}',
        );
      }
      if (f.severity == Severity.problem) problem = true;
    }
    return problem;
  }

  /// Extra detail, shown with `--verbose`.
  void detail(String text) {
    if (!verbose) return;
    _breakLive();
    context.err.writeln(_pad(text));
  }

  /// Runs [body] as one step of the command, called [title] — `Getting
  /// packages` — and returns what it returns.
  ///
  /// In plain text it prints `title…` first, as [info] does. At a terminal
  /// it shows `◦ title…` with the time ticking, then `✓ title  2.1s`, or
  /// `✗ title` and the last lines the step's programs printed.
  ///
  /// [body] gets a sink to pass to `Launcher.run` as `collect`: at a
  /// terminal without `--verbose`, the programs it starts (pub, Flutter)
  /// print there, out of sight unless the step fails. Elsewhere it gets
  /// null, and they print as they always did.
  Future<T> step<T>(
    String title,
    Future<T> Function(StringSink? collect) body,
  ) async {
    if (!style.colors) {
      info('$title…');
      return body(null);
    }
    final hidden = verbose ? null : StringBuffer();
    final watch = Stopwatch()..start();
    final live = LiveLine(context.err, live: hidden != null);
    String time() => style.dim(formatDuration(watch.elapsed));
    void draw() => live.show(_pad('${style.dim('◦')} $title…  ${time()}'));
    Timer? ticker;
    _breakLive();
    if (hidden != null) {
      _live = live;
      draw();
      ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => draw());
    } else {
      context.err.writeln(_pad('${style.dim('◦')} $title…'));
    }
    try {
      final value = await body(hidden);
      ticker?.cancel();
      live.close(_pad('${style.green('✓')} $title  ${time()}'));
      return value;
    } catch (_) {
      ticker?.cancel();
      live.close(_pad('${style.red('✗')} $title  ${time()}'));
      if (hidden != null) _printTail('$hidden');
      rethrow;
    } finally {
      if (identical(_live, live)) _live = null;
    }
  }

  /// Runs [body] as a step whose own output — a plugin's run, with steps of
  /// its own — shows below its title, indented, and returns what it
  /// returns. In plain text it prints `title…` first, as [info] does.
  Future<T> group<T>(String title, Future<T> Function() body) async {
    if (!style.colors) {
      info('$title…');
      return body();
    }
    final watch = Stopwatch()..start();
    String time() => style.dim(formatDuration(watch.elapsed));
    info('${style.cyan('▸')} ${style.bold(title)}');
    context.indent += 2;
    try {
      final value = await body();
      context.indent -= 2;
      info('${style.green('✓')} $title  ${time()}');
      return value;
    } catch (_) {
      context.indent -= 2;
      info('${style.red('✗')} $title  ${time()}');
      rethrow;
    }
  }

  /// A progress bar for a transfer called [title] — `Downloading Flutter
  /// 3.47.9` — redrawn in place at a terminal, a line at every tenth
  /// elsewhere. Feed it with [Progress.update]; end it with [Progress.done]
  /// or [Progress.fail].
  Progress progress(String title) {
    _breakLive();
    final live = LiveLine(context.err, live: style.colors);
    if (live.live) _live = live;
    return Progress(
      title,
      line: live,
      style: style,
      indent: ' ' * (style.colors ? context.indent : 0),
      note: info,
      onEnd: () {
        if (identical(_live, live)) _live = null;
      },
    );
  }

  /// Prints the JSON document for a run that ended with [exitCode] (an
  /// [error] message when it failed). Does nothing in text mode.
  void finish({required String command, required int exitCode, String? error}) {
    if (!json) return;
    context.out.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'ok': exitCode == 0,
        'command': command,
        'exitCode': exitCode,
        'result': result,
        'warnings': _warnings,
        'error': error,
      }),
    );
  }

  /// The last lines of what a failed step's programs printed, faint, so
  /// the reason is on screen.
  void _printTail(String printed) {
    const keep = 30;
    final lines = const LineSplitter()
        .convert(printed.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    final shown = lines.length > keep
        ? lines.sublist(lines.length - keep)
        : lines;
    if (lines.length > keep) {
      context.err.writeln(
        _pad(style.dim('  … ${lines.length - keep} lines before these'), 2),
      );
    }
    for (final l in shown) {
      context.err.writeln(_pad(style.dim(l), 2));
    }
  }

  /// Ends a live line that is up, so the next text starts a line of its
  /// own.
  void _breakLive() {
    _live?.interrupt();
    _live = null;
  }

  /// [text] indented by the context's indent (and [extra]) at a terminal;
  /// as it is in plain text.
  String _pad(String text, [int extra = 0]) {
    if (!style.colors) return text;
    final by = context.indent + extra;
    if (by <= 0 || text.isEmpty) return text;
    final space = ' ' * by;
    return text.split('\n').map((l) => l.isEmpty ? l : '$space$l').join('\n');
  }
}

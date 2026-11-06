/// Live lines at a terminal: a step's status and a download's progress.
library;

import 'package:meta/meta.dart';

import '../reporting/style.dart';
import 'live_line.dart';

/// [elapsed] as a person reads it: `0.4s`, `12s`, `2m 05s`.
String formatDuration(Duration elapsed) {
  final ms = elapsed.inMilliseconds;
  if (ms < 10000) return '${(ms / 1000).toStringAsFixed(1)}s';
  final s = elapsed.inSeconds;
  if (s < 60) return '${s}s';
  return '${s ~/ 60}m ${(s % 60).toString().padLeft(2, '0')}s';
}

/// [bytes] as a person reads it: `512 B`, `12 KB`, `1.2 MB`, `1.8 GB`.
String formatBytes(int bytes) {
  const units = ['KB', 'MB', 'GB', 'TB'];
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value < 10 ? value.toStringAsFixed(1) : value.round()} '
      '${units[unit]}';
}

/// The progress of a long transfer: a bar redrawn in place at a terminal,
/// a line at every tenth otherwise. Made by `Output.progress`.
final class Progress {
  /// Progress called [title], drawn on [line] in [style], indented by
  /// [indent]; [note] prints a line when there is no live bar.
  @internal
  Progress(
    this.title, {
    required LiveLine line,
    required Style style,
    required String indent,
    required void Function(String text) note,
    void Function()? onEnd,
  }) : _line = line,
       _style = style,
       _indent = indent,
       _note = note,
       _onEnd = onEnd {
    if (!_line.live) _note('$title…');
  }

  /// What is moving: `Downloading Flutter 3.47.9`.
  final String title;

  final LiveLine _line;
  final Style _style;
  final String _indent;
  final void Function(String text) _note;
  final void Function()? _onEnd;
  final Stopwatch _watch = Stopwatch()..start();
  Duration _drawn = const Duration(days: -1);
  int _tenths = 0;
  int _received = 0;
  int? _total;

  /// Moves the bar to [received] of [total] bytes ([total] null when
  /// unknown).
  void update(int received, int? total) {
    _received = received;
    _total = total;
    if (!_line.live) {
      if (total == null || total <= 0) return;
      final tenths = received * 10 ~/ total;
      if (tenths > _tenths && tenths < 10) {
        _tenths = tenths;
        _note(
          '$title: ${tenths * 10}% (${formatBytes(received)} of '
          '${formatBytes(total)})',
        );
      }
      return;
    }
    // A few times a second is enough, and keeps a fast transfer fast.
    final now = _watch.elapsed;
    if (now - _drawn < const Duration(milliseconds: 100) && received != total) {
      return;
    }
    _drawn = now;
    _line.show('$_indent${_style.dim('◦')} $title  ${_bar()}');
  }

  /// Ends it as finished, saying [summary] (default: how much in how
  /// long).
  void done([String? summary]) {
    final what =
        summary ??
        '${formatBytes(_total ?? _received)} in '
            '${formatDuration(_watch.elapsed)}';
    if (_line.live) {
      _line.close('$_indent${_style.green('✓')} $title  ${_style.dim(what)}');
    } else {
      _note('$title: done ($what).');
    }
    _onEnd?.call();
  }

  /// Ends it as failed.
  void fail() {
    if (_line.live) {
      _line.close('$_indent${_style.red('✗')} $title');
    }
    _onEnd?.call();
  }

  String _bar() {
    final total = _total;
    final got = formatBytes(_received);
    if (total == null || total <= 0) {
      return _style.dim('$got  ${formatDuration(_watch.elapsed)}');
    }
    const width = 20;
    final part = (_received / total).clamp(0.0, 1.0);
    final full = (part * width).floor();
    final bar = '${'█' * full}${'░' * (width - full)}';
    final seconds = _watch.elapsed.inMilliseconds / 1000;
    final rate = seconds > 0 ? _received / seconds : 0.0;
    final left = rate > 0
        ? formatDuration(
            Duration(seconds: ((total - _received) / rate).round()),
          )
        : '';
    return '${_style.cyan(bar)} ${(part * 100).floor().toString().padLeft(3)}%'
        '  ${_style.dim('$got of ${formatBytes(total)}'
        '${rate > 0 ? '  ${formatBytes(rate.round())}/s' : ''}'
        '${left.isEmpty ? '' : '  $left left'}')}';
  }
}

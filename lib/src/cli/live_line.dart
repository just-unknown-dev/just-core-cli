/// One status line at a terminal, redrawn in place.
library;

import 'package:meta/meta.dart';

/// A status line at a terminal, drawn again in place as it changes.
///
/// Anything else printed while it is up first [interrupt]s it: the line
/// stays as it was, and stops being redrawn.
@internal
final class LiveLine {
  /// A line on [sink], drawn in place only when [live]: otherwise [show]
  /// does nothing and only [close]'s text is printed.
  LiveLine(this._sink, {required this.live});

  final StringSink _sink;

  /// Whether it is drawn in place.
  final bool live;

  bool _open = false;
  bool _stopped = false;

  /// Draws [text] over what the line showed.
  void show(String text) {
    if (!live || _stopped) return;
    _sink.write('\r\x1B[2K$text');
    _open = true;
  }

  /// Leaves the line as it is and moves on, for other output: it isn't
  /// drawn again.
  void interrupt() {
    _stopped = true;
    if (!_open) return;
    _sink.writeln();
    _open = false;
  }

  /// Takes the line down and prints [text] in its place.
  void close(String text) {
    _stopped = true;
    if (_open) _sink.write('\r\x1B[2K');
    _open = false;
    _sink.writeln(text);
  }
}

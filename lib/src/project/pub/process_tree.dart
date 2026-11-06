/// Stopping a program that ran too long, with what it started.
library;

import 'dart:io';

import 'package:meta/meta.dart';

/// How long a finished program's output may stay open — held by a child it
/// left running — before it is read as it is.
@internal
const Duration outputDrainTime = Duration(seconds: 10);

/// Stops [process] and what it started: on Windows the whole tree
/// (`taskkill /T /F`) — a `.bat` runs under cmd.exe, which alone would
/// otherwise be stopped, leaving its Dart running — and elsewhere its
/// children first (`pkill -P`), then itself.
@internal
void stopProcessTree(Process process) {
  try {
    if (Platform.isWindows) {
      final r = Process.runSync('taskkill', [
        '/T',
        '/F',
        '/PID',
        '${process.pid}',
      ]);
      if (r.exitCode == 0) return;
    } else {
      Process.runSync('pkill', ['-KILL', '-P', '${process.pid}']);
    }
  } on Object {
    // Stopped below, alone.
  }
  process.kill(ProcessSignal.sigkill);
}

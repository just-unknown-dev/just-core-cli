/// One holder at a time for a lock file: what the project lock and the
/// Flutter SDK installs are made of.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';

import '../file_writes.dart';
import '../windows/windows_processes.dart';

/// A lock file, made exclusively, naming its holder: the process id, where
/// it runs (the machine, the system and, on Linux, the pid namespace and
/// boot) and a random token.
///
/// While it is held it is touched every [heartbeat]; one left untouched for
/// [stale] belongs to a holder that died, and is taken over — at once when
/// its holder ran here and is no longer running. Only its holder's
/// [release] removes it. The heartbeat is a timer, so a holder keeps its
/// event loop free (its long work async) or the lock goes stale under it.
@internal
final class FileLock {
  FileLock._(this.file, this._token) {
    _beat = Timer.periodic(heartbeat, (_) => _touch());
  }

  /// The lock file.
  final File file;

  final String _token;
  Timer? _beat;

  /// How often a held lock is touched.
  static const Duration heartbeat = Duration(seconds: 30);

  /// How long a lock may go untouched before it counts as left by a crash.
  static const Duration stale = Duration(minutes: 10);

  /// Takes the lock [file], or returns null when another holder has it.
  /// Throws a [FileSystemException] when the lock can't be made at all (a
  /// read-only folder, a path too long); [what] names it there.
  static FileLock? tryAcquire(File file, {String what = 'the lock'}) {
    final token = _newToken();
    for (var attempt = 1; ; attempt++) {
      try {
        file.createSync(exclusive: true);
      } on FileSystemException catch (e) {
        final held = _Holder.read(file);
        if (held == null) {
          // Released in between — or the file can't be made at all.
          if (attempt < 3) continue;
          throw FileSystemException(
            'Could not make $what',
            file.path,
            e.osError,
          );
        }
        if (DateTime.now().difference(held.touched) <= stale &&
            !_crashedHere(held)) {
          return null;
        }
        // Left by a crash: out of the way with it, then try again.
        if (attempt >= 3) return null;
        _takeOver(file, held, token);
        continue;
      }
      try {
        file.writeAsStringSync(
          jsonEncode({
            'pid': pid,
            ..._here,
            'token': token,
            'since': DateTime.now().toUtc().toIso8601String(),
          }),
          flush: true,
        );
      } on FileSystemException {
        try {
          file.deleteSync();
        } on FileSystemException {
          // It goes stale on its own.
        }
        rethrow;
      }
      return FileLock._(file, token);
    }
  }

  /// Whether [file] is a live lock: touched within [stale], its holder not
  /// known to have stopped.
  static bool isHeld(File file) {
    final held = _Holder.read(file);
    return held != null &&
        DateTime.now().difference(held.touched) <= stale &&
        !_crashedHere(held);
  }

  /// Who holds [file], for a message; null when there is no lock file.
  static LockHolder? holderOf(File file) {
    final held = _Holder.read(file);
    if (held == null) return null;
    final json = held.json;
    final holder = json['pid'];
    final host = json['host'];
    return LockHolder._(
      pid: holder is int ? holder : null,
      host: host is String && host.isNotEmpty ? host : null,
      touched: held.touched,
      restartedSince: _restartedSince(json),
    );
  }

  /// Whether lock [json] was written on this machine and system before it
  /// last restarted: the same host and system, another boot.
  static bool _restartedSince(Map<String, Object?> json) {
    final boot = _here['bootId'];
    final theirs = json['bootId'];
    return boot != null &&
        theirs is String &&
        theirs.isNotEmpty &&
        theirs != boot &&
        json['host'] == _here['host'] &&
        json['os'] == _here['os'];
  }

  /// Moves the stale lock [held] out of [file]'s way, under a name of this
  /// taker's own ([token]). A rename is atomic, so of several tools taking
  /// it over at once only one moves it. What was moved is then checked: a
  /// lock that isn't [held] — one another tool made after taking it over
  /// first — is put back.
  static void _takeOver(File file, _Holder held, String token) {
    final moved = File('${file.path}.$token.stale');
    try {
      file.renameSync(moved.path);
    } on FileSystemException {
      return; // Gone already: another tool took it over first.
    }
    if (_Holder.read(moved) != held) {
      try {
        // Its name and time unchanged, so its holder goes on as before.
        // (Should yet another lock be there by now, that one stays.)
        if (!file.existsSync()) {
          moved.renameSync(file.path);
          return;
        }
      } on FileSystemException {
        // Put back it can't be: removed below, as a lost race.
      }
    }
    try {
      moved.deleteSync();
    } on FileSystemException {
      // A leftover beside the lock, harmless.
    }
  }

  /// Lets the next holder in: removes the lock, if it is still this one.
  void release() {
    _beat?.cancel();
    _beat = null;
    try {
      if (_tokenOf(file.readAsStringSync()) != _token) return;
      retryOnLock(file.deleteSync);
    } on FileSystemException {
      // Already gone, or can't be removed: it goes stale on its own.
    }
  }

  void _touch() {
    try {
      if (_tokenOf(file.readAsStringSync()) != _token) {
        // Taken over: this one is no longer held.
        _beat?.cancel();
        _beat = null;
        return;
      }
      file.setLastModifiedSync(DateTime.now());
    } on FileSystemException {
      // Busy for a moment: touched at the next beat.
    }
  }

  static String? _tokenOf(String text) {
    try {
      final json = jsonDecode(text);
      return json is Map && json['token'] is String
          ? json['token'] as String
          : null;
    } on FormatException {
      return null;
    }
  }

  /// Whether [held] names a process in this process space — not this one
  /// — that is no longer running: a crash, its lock free to take over at
  /// once.
  ///
  /// A machine's name is not enough: WSL beside Windows, or a Flatpak
  /// sandbox beside its Linux host, shares the name but not the process
  /// ids. So the lock must name the same machine, the same system and, on
  /// Linux, the same pid namespace and boot ([_here]); a lock that doesn't
  /// (one from elsewhere, or from an older `just`) waits for [stale].
  static bool _crashedHere(_Holder held) {
    final json = held.json;
    final holder = json['pid'];
    if (holder is! int || holder == pid) return false;
    for (final key in _identity) {
      final mine = _here[key];
      if (mine == null || mine.isEmpty || json[key] != mine) return false;
    }
    return !_running(holder);
  }

  /// The keys of [_here] that must all match.
  static List<String> get _identity => [
    'host',
    'os',
    if (Platform.isLinux || Platform.isAndroid) ...['pidNamespace', 'bootId'],
  ];

  /// Where this process runs, as a lock records it: the machine's name,
  /// the system and — on Linux, where a sandbox or WSL can share the name
  /// — the pid namespace (`/proc/self/ns/pid`) and the boot
  /// (`/proc/sys/kernel/random/boot_id`). A value that can't be read is
  /// left out, and then no lock is taken over early.
  static final Map<String, String> _here = () {
    final here = {'host': _host(), 'os': Platform.operatingSystem};
    if (Platform.isLinux || Platform.isAndroid) {
      try {
        here['pidNamespace'] = Link('/proc/self/ns/pid').targetSync();
      } on Object {
        // Left out: see above.
      }
      try {
        here['bootId'] = File(
          '/proc/sys/kernel/random/boot_id',
        ).readAsStringSync().trim();
      } on Object {
        // Left out: see above.
      }
    }
    return here;
  }();

  /// Whether process [id] runs here. True when it can't be told. Never
  /// waits on another program for long: Linux reads `/proc`, macOS asks
  /// `kill -0`, and Windows asks the system for its process list directly
  /// ([windowsProcessRuns]).
  static bool _running(int id) {
    try {
      if (Platform.isLinux || Platform.isAndroid) {
        return Directory('/proc/$id').existsSync();
      }
      if (Platform.isMacOS) {
        final r = Process.runSync('kill', ['-0', '$id']);
        return r.exitCode == 0 || '${r.stderr}'.contains('not permitted');
      }
      if (Platform.isWindows) return windowsProcessRuns(id) ?? true;
    } on Object {
      return true;
    }
    return true;
  }

  static String _newToken() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  static String _host() {
    try {
      return Platform.localHostname;
    } on Object {
      return '';
    }
  }
}

/// Who holds a lock, as [FileLock.holderOf] found it.
@internal
final class LockHolder {
  const LockHolder._({
    required this.pid,
    required this.host,
    required this.touched,
    required this.restartedSince,
  });

  /// The holder's process id, when the lock names one.
  final int? pid;

  /// The machine it runs on, when the lock names one.
  final String? host;

  /// When the lock was last touched.
  final DateTime touched;

  /// Whether it was written on this machine and system before it last
  /// restarted: left by a crash, though a pid from another boot proves
  /// nothing.
  final bool restartedSince;

  /// ` (process 123 on host)`, or empty when the lock names no process.
  String get who =>
      pid == null ? '' : ' (process $pid${host == null ? '' : ' on $host'})';

  /// Whole minutes until the lock may be taken over.
  int get minutesLeft {
    final rest = FileLock.stale - DateTime.now().difference(touched);
    return rest.isNegative ? 0 : (rest.inSeconds / 60).ceil();
  }
}

/// A lock file as found: its text and when it was last touched.
final class _Holder {
  const _Holder(this.text, this.touched);

  /// [file]'s holder, or null when there is no lock file.
  static _Holder? read(File file) {
    try {
      if (!file.existsSync()) return null;
      return _Holder(file.readAsStringSync(), file.lastModifiedSync());
    } on FileSystemException {
      return null;
    }
  }

  final String text;
  final DateTime touched;

  /// [text] as the JSON a lock holds; empty when it isn't.
  Map<String, Object?> get json {
    try {
      final v = jsonDecode(text);
      return v is Map<String, Object?> ? v : const {};
    } on FormatException {
      return const {};
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _Holder && other.text == text && other.touched == touched;

  @override
  int get hashCode => Object.hash(text, touched);
}

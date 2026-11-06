/// One change at a time per project: the project lock.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../foundation/paths.dart';
import '../file_writes.dart';
import '../just_project.dart';
import '../windows/windows_processes.dart';
import 'changes_folder.dart';

/// Another tool is changing the project right now.
final class ProjectBusyException implements Exception {
  /// The project is held by another tool, as [message] says.
  const ProjectBusyException(this.message);

  /// What to tell the user.
  final String message;

  @override
  String toString() => message;
}

/// One change at a time per project: an install, an edit, an upgrade.
///
/// The lock is a file in [JustProject.changesDir], made exclusively, naming
/// its holder: the process id, where it runs (the machine, the system and,
/// on Linux, the pid namespace and boot) and a random token. While it is
/// held it is touched every [heartbeat]; one left untouched for [stale]
/// belongs to a holder that died, and is taken over — at once when its
/// holder ran here and is no longer running. Only its holder's [release]
/// removes it. A live lock where just_core_cli 0.1 kept it
/// (`.dart_tool/just_core_cli/lock`) holds the project too, so an older
/// tool's change is never run beside.
final class ProjectLock {
  ProjectLock._(this._file, this._token) {
    _beat = Timer.periodic(heartbeat, (_) => _touch());
  }

  final File _file;
  final String _token;
  Timer? _beat;

  /// Where the lock lives in a project.
  static const String path = '${JustProject.changesDir}/lock';

  /// How often a held lock is touched.
  static const Duration heartbeat = Duration(seconds: 30);

  /// How long a lock may go untouched before it counts as left by a crash.
  static const Duration stale = Duration(minutes: 10);

  /// Takes the lock on [project]. Throws [ProjectBusyException] when
  /// another change holds it, naming the holder, the lock file and when it
  /// goes stale.
  static ProjectLock acquire(JustProject project) =>
      tryAcquire(project) ?? (throw ProjectBusyException(_busy(project)));

  static String _busy(JustProject project) {
    var file = project.file(path);
    if (!file.existsSync() && _legacyHeld(project)) {
      file = project.file(legacyLock);
    }
    final held = _Holder.read(file);
    var who = '';
    var left = '';
    if (held != null) {
      final json = held.json;
      final holder = json['pid'];
      final host = json['host'];
      if (holder is int) {
        who =
            ' (process $holder${host is String && host.isNotEmpty ? ' on $host' : ''})';
      }
      final rest = stale - DateTime.now().difference(held.touched);
      final minutes = rest.isNegative ? 0 : (rest.inSeconds / 60).ceil();
      if (_restartedSince(json)) {
        // Left by a crash before a restart: nothing holds it, but a pid
        // from another boot says nothing, so it waits like any other.
        return 'A change in this project$who was cut short: this machine '
            'has restarted since. Its lock, ${normalPath(file.path)}, is '
            'taken over $minutes min after its last heartbeat — or delete '
            'it to go on now.';
      }
      left =
          ' If nothing is running, it is taken over $minutes min after '
          'its last heartbeat — or delete it to go on now';
    }
    return 'Another change is running in this project$who. Wait for it to '
        'finish. Its lock is ${normalPath(file.path)}.$left.';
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

  /// Takes the lock on [project], or returns null when another change holds
  /// it. Throws a [FileSystemException] when the lock can't be made at all
  /// (a read-only folder, a path too long).
  static ProjectLock? tryAcquire(JustProject project) {
    final file = project.file(path);
    changesFolder(project);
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
            'Could not make the project lock',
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
      final lock = ProjectLock._(file, token);
      if (_legacyHeld(project)) {
        // An older tool is changing the project: it goes first.
        lock.release();
        return null;
      }
      return lock;
    }
  }

  /// Whether a live lock is where just_core_cli 0.1 kept it: one touched
  /// within [stale], whose holder isn't known to have stopped.
  static bool _legacyHeld(JustProject project) {
    final held = _Holder.read(project.file(legacyLock));
    return held != null &&
        DateTime.now().difference(held.touched) <= stale &&
        !_crashedHere(held);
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

  /// Lets the next change in: removes the lock, if it is still this one.
  void release() {
    _beat?.cancel();
    _beat = null;
    try {
      if (_tokenOf(_file.readAsStringSync()) != _token) return;
      retryOnLock(_file.deleteSync);
    } on FileSystemException {
      // Already gone, or can't be removed: it goes stale on its own.
    }
  }

  void _touch() {
    try {
      if (_tokenOf(_file.readAsStringSync()) != _token) {
        // Taken over: this one is no longer held.
        _beat?.cancel();
        _beat = null;
        return;
      }
      _file.setLastModifiedSync(DateTime.now());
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

/// One change at a time per project: the project lock.
library;

import 'dart:io';

import '../../foundation/paths.dart';
import '../just_project.dart';
import 'changes_folder.dart';
import 'file_lock.dart';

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
  ProjectLock._(this._lock);

  final FileLock _lock;

  /// Where the lock lives in a project.
  static const String path = '${JustProject.changesDir}/lock';

  /// How often a held lock is touched.
  static const Duration heartbeat = FileLock.heartbeat;

  /// How long a lock may go untouched before it counts as left by a crash.
  static const Duration stale = FileLock.stale;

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
    final held = FileLock.holderOf(file);
    var who = '';
    var left = '';
    if (held != null) {
      who = held.who;
      final minutes = held.minutesLeft;
      if (held.restartedSince) {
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

  /// Takes the lock on [project], or returns null when another change holds
  /// it. Throws a [FileSystemException] when the lock can't be made at all
  /// (a read-only folder, a path too long).
  static ProjectLock? tryAcquire(JustProject project) {
    final file = project.file(path);
    changesFolder(project);
    final lock = FileLock.tryAcquire(file, what: 'the project lock');
    if (lock == null) return null;
    if (_legacyHeld(project)) {
      // An older tool is changing the project: it goes first.
      lock.release();
      return null;
    }
    return ProjectLock._(lock);
  }

  /// Whether a live lock is where just_core_cli 0.1 kept it: one touched
  /// within [stale], whose holder isn't known to have stopped.
  static bool _legacyHeld(JustProject project) =>
      FileLock.isHeld(project.file(legacyLock));

  /// Lets the next change in: removes the lock, if it is still this one.
  void release() => _lock.release();
}

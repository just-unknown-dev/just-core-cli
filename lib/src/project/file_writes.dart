/// How files are written: never seen half-written.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Writes [text] to [file] so that it is never seen half-written: into a
/// temporary `.saving` file beside it — named for this write alone, so two
/// writers never share one — then renamed over it. The temporary file is
/// removed when anything fails.
///
/// A [file] that is a symbolic link is written through: its target gets
/// the new text, and the link stays a link — wherever it leads, outside a
/// project too: this writes the file it is given. A `ProjectTransaction`'s
/// writes follow a link only while it stays inside the project. On macOS
/// and Linux the file keeps its permissions (an executable script stays
/// executable).
void writeTextAtomic(File file, String text) =>
    writeBytesAtomic(file, utf8.encode(text));

/// [writeTextAtomic] for bytes.
void writeBytesAtomic(File file, List<int> bytes) =>
    _replaceAtomic(file, (temp) => temp.writeAsBytesSync(bytes, flush: true));

/// Replaces [file] with a copy of [from], as [writeBytesAtomic] writes:
/// never seen half-written, through a symbolic link, and with [from]'s
/// permissions on macOS and Linux.
void copyAtomic(File from, File file) =>
    _replaceAtomic(file, (temp) => from.copySync(temp.path), seed: false);

/// Fills a temporary file beside [file]'s target with [fill], then renames
/// it over the target. With [seed], the temporary file starts as a copy of
/// the target when it exists, so a POSIX file keeps its mode: `File.copy`
/// keeps it, and writing into an existing file does not change it.
void _replaceAtomic(
  File file,
  void Function(File temp) fill, {
  bool seed = true,
}) {
  final target = _throughLinks(file);
  target.parent.createSync(recursive: true);
  final unique = _random.nextInt(1 << 32).toRadixString(36);
  final temp = File('${target.path}.$pid-${_writes++}-$unique.saving');
  try {
    if (seed && !Platform.isWindows && target.existsSync()) {
      try {
        target.copySync(temp.path);
      } on FileSystemException {
        // Gone in between (another tool replaced or removed it): written
        // as a new file. Any other failure is the write's own.
        if (target.existsSync()) rethrow;
      }
    }
    fill(temp);
    retryOnLock(() => temp.renameSync(target.path));
  } on Object {
    try {
      if (temp.existsSync()) temp.deleteSync();
    } on FileSystemException {
      // Nothing more to do; the original error says what went wrong.
    }
    rethrow;
  }
}

/// [file], or — when it is a symbolic link — the file it points at, at the
/// end of any chain of links (a dangling link: where it points).
File _throughLinks(File file) {
  var path = file.path;
  for (var hops = 0; hops < 32; hops++) {
    if (!FileSystemEntity.isLinkSync(path)) return File(path);
    final to = Link(path).targetSync();
    path = File(to).isAbsolute ? to : '${File(path).parent.path}/$to';
  }
  throw FileSystemException('Too many symbolic links', file.path);
}

final Random _random = Random();
int _writes = 0;

/// Runs [action], retrying a few times with growing pauses when Windows
/// says a file is in use (an antivirus scan, an indexer, the analyzer).
T retryOnLock<T>(T Function() action, {int attempts = 6}) {
  for (var i = 1; ; i++) {
    try {
      return action();
    } on FileSystemException catch (e) {
      final code = e.osError?.errorCode;
      final locked = Platform.isWindows && (code == 5 || code == 32);
      if (!locked || i >= attempts) rethrow;
      sleep(Duration(milliseconds: 50 * i * i));
    }
  }
}

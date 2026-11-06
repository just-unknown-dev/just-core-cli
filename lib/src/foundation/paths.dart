/// Paths as text: `/` between parts, `.` and `..` resolved. Pure Dart,
/// so it works on every platform.
library;

/// [path] with `/` between parts and no trailing `/` (a drive root such as
/// `C:/` keeps its own).
String normalPath(String path) {
  var p = path.replaceAll(r'\', '/');
  while (p.length > 1 && p.endsWith('/') && !p.endsWith(':/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// The part of [path] (with `/`) no `..` climbs above: a drive (`C:/`), a
/// network share (`//server/share/`) or `/`; empty for a relative path.
String pathRoot(String path) {
  final unc = RegExp(r'^//[^/]+/[^/]+(/|$)').firstMatch(path);
  if (unc != null) {
    final m = unc[0]!;
    return m.endsWith('/') ? m : '$m/';
  }
  final drive = RegExp(r'^[A-Za-z]:(/|$)').firstMatch(path);
  if (drive != null) return '${path.substring(0, 2)}/';
  return path.startsWith('/') ? '/' : '';
}

/// [path] with `/` between parts and its `.` and `..` parts resolved:
/// `C:/app/./lib/../assets` is `C:/app/assets`. A drive, a network share
/// or `/` keeps its own form, and `..` never climbs above it.
String resolveDots(String path) {
  final p = path.replaceAll(r'\', '/');
  final head = pathRoot(p);
  final out = <String>[];
  for (final part in p.substring(head.length).split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isNotEmpty && out.last != '..') {
        out.removeLast();
      } else if (head.isEmpty) {
        out.add('..');
      }
      continue;
    }
    out.add(part);
  }
  final rest = out.join('/');
  if (head.isEmpty) return rest.isEmpty ? '.' : rest;
  // A share is written without its last `/` unless it is the whole path.
  if (head.startsWith('//')) {
    return rest.isEmpty ? head.substring(0, head.length - 1) : '$head$rest';
  }
  return '$head$rest';
}

/// [path] as an absolute path, from the folder [base] (absolute) when it is
/// relative: `/` between parts, its `.` and `..` resolved.
///
/// With [windows], it reads [path] as Windows does: `C:\games` and
/// `\\server\share` are absolute; `\games` (or `/games`) starts at the
/// root of [base]'s drive or share; and `C:games` is relative to the
/// folder [base] is in when [base] is on drive `C:`, else to that drive's
/// root (a process keeps one folder per drive; a tool knows only its own).
/// Elsewhere a path is absolute when it starts with `/`.
String resolvePath(String base, String path, {required bool windows}) {
  if (!windows) {
    return resolveDots(path.startsWith('/') ? path : '$base/$path');
  }
  final p = path.replaceAll(r'\', '/');
  // A drive with its `/` (`C:/x`), or a share: absolute.
  if (p.startsWith('//') || RegExp(r'^[A-Za-z]:/').hasMatch(p)) {
    return resolveDots(p);
  }
  final b = normalPath(base);
  if (p.startsWith('/')) {
    final root = pathRoot(b);
    return resolveDots(root.isEmpty ? p : '$root${p.substring(1)}');
  }
  final drive = RegExp(r'^([A-Za-z]):(.*)$').firstMatch(p);
  if (drive != null) {
    final letter = drive[1]!.toUpperCase();
    final rest = drive[2]!;
    final sameDrive =
        b.length >= 2 && b[1] == ':' && b[0].toUpperCase() == letter;
    return resolveDots(sameDrive ? '$b/$rest' : '$letter:/$rest');
  }
  return resolveDots('$b/$p');
}

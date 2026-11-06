/// A part of a file to fetch: an HTTP `Range`.
library;

/// A part of a file to fetch: an HTTP `Range` of bytes, so a tool can read
/// a zip's directory, or one file in it, without downloading all of it.
final class ByteRange {
  /// Bytes [start] to [end], both included.
  ByteRange(int start, int end) : _start = start, _end = end, _suffix = null {
    if (start < 0 || end < start) {
      throw ArgumentError('Not a byte range: $start-$end.');
    }
  }

  /// The last [length] bytes of the file (all of it, when it is shorter).
  ByteRange.suffix(int length) : _start = null, _end = null, _suffix = length {
    if (length < 1) throw ArgumentError('Not a byte range: the last $length.');
  }

  final int? _start;
  final int? _end;
  final int? _suffix;

  /// How many bytes it asks for, at most.
  int get length => _suffix ?? _end! - _start! + 1;

  /// The `Range` header asking for it.
  String get header =>
      _suffix != null ? 'bytes=-$_suffix' : 'bytes=$_start-$_end';

  /// What a `Content-Range` header ([contentRange]) says was sent, when it
  /// is exactly this part of the file — clipped to the file's end, as a
  /// server does; null when it is anything else.
  ({int start, int end, int total})? answeredBy(String? contentRange) {
    final m = RegExp(
      r'^bytes (\d{1,18})-(\d{1,18})/(\d{1,18})$',
    ).firstMatch(contentRange?.trim() ?? '');
    if (m == null) return null;
    final first = int.parse(m[1]!);
    final last = int.parse(m[2]!);
    final total = int.parse(m[3]!);
    if (last < first || last >= total) return null;
    final suffix = _suffix;
    final int wantFirst;
    final int wantLast;
    if (suffix != null) {
      wantFirst = total > suffix ? total - suffix : 0;
      wantLast = total - 1;
    } else {
      wantFirst = _start!;
      wantLast = _end! < total ? _end : total - 1;
    }
    if (first != wantFirst || last != wantLast) return null;
    return (start: first, end: last, total: total);
  }

  @override
  String toString() => header;
}

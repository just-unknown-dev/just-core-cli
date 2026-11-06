/// The lines a new project's `.gitignore` gets.
library;

import '../manifests/project_paths.dart';

/// A project's `.gitignore`, added to without disturbing it.
abstract final class GitIgnores {
  /// What every project ignores: its links to local checkouts
  /// (`just dev link`), whose paths are this machine's.
  static const List<String> links = ['pubspec_overrides.yaml'];

  /// The entries among [entries] that [text] (a `.gitignore`) does not
  /// ignore, as lines of their own.
  static List<String> missing(String text, Iterable<String> entries) {
    final have = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).toSet();
    return [
      for (final e in entries)
        if (!have.contains(e)) e,
    ];
  }

  /// [text] (a `.gitignore`) with [entries] ignored, the missing ones added
  /// at the end under [comment] (each of its lines a `#` comment), in the
  /// file's own line endings; unchanged when it ignores them all.
  static String withEntries(
    String text,
    Iterable<String> entries, {
    String? comment,
  }) {
    final add = missing(text, entries);
    if (add.isEmpty) return text;
    final nl = text.contains('\r\n') ? '\r\n' : '\n';
    final lead = text.isEmpty || text.endsWith(nl) ? '' : nl;
    final note = comment == null
        ? ''
        : [for (final l in comment.split('\n')) '# $l$nl'].join();
    // A blank line before the new entries, unless the file was empty.
    final gap = text.isEmpty ? '' : nl;
    return '$text$lead$gap$note${add.join(nl)}$nl';
  }

  /// [text] with [links] ignored.
  static String withLinks(String text) => withEntries(
    text,
    links,
    comment: 'Links to local checkouts (`just dev link`): machine-local.',
  );

  /// The default trash: where a change's replaced and removed folders go
  /// ([ProjectPaths.trashRoot]), restorable but not shared.
  static const List<String> trash = ['${ProjectPaths.trashRoot}/'];

  /// [text] with what every new project ignores: [links] and [trash].
  static String withDefaults(String text) => withEntries(
    withLinks(text),
    trash,
    comment: 'What changes by `just` and its plugins moved aside: restorable.',
  );
}

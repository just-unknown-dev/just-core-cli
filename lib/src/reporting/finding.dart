/// What a check found: `just doctor`'s findings, and a plugin's own
/// `doctor` hook's. Printed with `Output.findings`.
library;

import '../foundation/json_fields.dart';

/// How bad a finding is.
enum Severity {
  /// All is well.
  ok,

  /// Worth fixing; nothing is broken yet.
  warning,

  /// Broken, or will break: a build, a teammate's clone, a release.
  problem,
}

/// One thing a check found.
final class Finding {
  /// [message] at [severity], with [fix] saying what to do, under the
  /// heading [section] (`Flutter`) when there is one.
  const Finding(this.severity, this.message, {this.fix, this.section});

  /// How bad it is.
  final Severity severity;

  /// What was found.
  final String message;

  /// What to do about it.
  final String? fix;

  /// What it is about — `Tools`, `Flutter`, `Project`, `Plugins` — for a
  /// heading at a terminal. Null: no heading of its own.
  final String? section;

  /// This finding for `--json`.
  Map<String, Object?> toJson() => compactJson({
    'severity': severity.name,
    'message': message,
    'fix': fix,
    'section': section,
  });

  /// A copy under [section], unless it has one already.
  Finding inSection(String section) => this.section != null
      ? this
      : Finding(severity, message, fix: fix, section: section);

  /// The mark `just doctor` prints before it: `ok`, `!` or `x`.
  String get mark => switch (severity) {
    Severity.ok => 'ok',
    Severity.warning => ' !',
    Severity.problem => ' x',
  };
}

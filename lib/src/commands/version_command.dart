/// `just version`.
library;

import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/project_pin.dart';

/// `just version`: the tool's version, and the project's when it pins one.
@internal
final class VersionCommand extends JustCommand {
  /// The command.
  VersionCommand();

  @override
  String get name => 'version';

  @override
  String get description => "Print the tool's version.";

  @override
  Future<int> run() async {
    final project = context.project;
    final pinned = project == null ? null : ProjectPin.resolvedVersion(project);
    output
      ..result = {'version': context.version, 'project': pinned}
      ..line('just_core_cli ${context.version}');
    if (pinned != null && pinned != context.version) {
      output.line('(this project pins just_core_cli $pinned)');
    }
    return 0;
  }
}

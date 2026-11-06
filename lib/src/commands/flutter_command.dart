/// `just flutter …` and `just dart …`: Flutter and Dart from the SDK the
/// project pins.
library;

import 'package:args/args.dart';
import 'package:meta/meta.dart';

import '../cli/command.dart';
import '../cli/flutter_choice.dart';
import '../cli/plugins/plugin_launch.dart';
import '../project/user_paths.dart';
import '../reporting/command_failures.dart';

/// `just flutter <args>` or `just dart <args>`: runs the project's Flutter
/// SDK — the version it pins, installed when the user says so
/// ([pinnedFlutter]) — with every argument as given, in the folder `just`
/// was run in, with the terminal handed over. Its exit code is the
/// program's.
///
/// So a project's own commands (`just flutter pub add http`, `just flutter
/// test`) use the same SDK as the rest of `just`, whichever `flutter` is on
/// the PATH. `just`'s own options go before the name: `just --yes flutter
/// build web`.
@internal
final class FlutterCommand extends JustCommand {
  /// `just flutter`.
  FlutterCommand.flutter() : _dart = false;

  /// `just dart`.
  FlutterCommand.dart() : _dart = true;

  final bool _dart;

  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  String get name => _dart ? 'dart' : 'flutter';

  @override
  String get description => _dart
      ? "Run Dart from the Flutter SDK the project pins: `just dart run`, "
            '`just dart format .`.'
      : 'Run the Flutter SDK the project pins: `just flutter pub add http`, '
            '`just flutter test`.';

  @override
  String get invocation => '${context.invokedAs} $name <arguments>';

  @override
  bool get passesArgumentsOn => true;

  @override
  bool get printsOwnDocument => true;

  /// Flutter commands that would change an SDK `just` installed for a pin.
  static const _changesTheSdk = {'upgrade', 'downgrade', 'channel'};

  @override
  Future<int> run() async {
    final args = argResults?.rest ?? const <String>[];
    final root = context.project?.root ?? context.workingDirectory;
    final sdk = await pinnedFlutter(context, output, yes: yes, root: root);
    if (_dart) {
      return context.launcher.run(
        dartExecutable(sdk),
        args,
        workingDirectory: context.workingDirectory,
        environment: {'FLUTTER_ROOT': ?sdk?.root, ..._checked()},
      );
    }
    if (sdk == null) {
      throw const CommandFailure(
        'Flutter was not found. Install it, put it on the PATH, or set '
        'FLUTTER_ROOT.',
      );
    }
    final own = UserPaths.flutterDir(environment: context.environment);
    final managed = own != null && sdk.root.startsWith('$own/');
    final first = args.where((a) => !a.startsWith('-')).firstOrNull;
    if (managed && _changesTheSdk.contains(first)) {
      throw CommandFailure(
        '`flutter $first` would change Flutter ${sdk.flutterVersion ?? ''} '
        'in ${sdk.root}, which projects pin. To use another version, change '
        '"flutter" in just.json, or install it with '
        '`${context.invokedAs} sdk install <version>`.',
      );
    }
    return context.launcher.run(
      sdk.flutter,
      args,
      workingDirectory: context.workingDirectory,
      environment: _checked(),
    );
  }

  /// Tells a `just` the program starts that the Flutter question was dealt
  /// with ([flutterCheckedVariable]).
  Map<String, String> _checked() => {
    if (flutterChecked(context)) flutterCheckedVariable: '1',
  };
}

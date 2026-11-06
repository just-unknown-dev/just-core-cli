/// Which Flutter a command runs with: the version its project pins, found
/// or installed — or, when the user won't have it installed, another one,
/// with a warning.
library;

import 'package:meta/meta.dart';

import '../fetch/flutter_installer.dart';
import '../fetch/http_fetcher.dart';
import '../project/pub/flutter_sdk.dart';
import '../project/sdk_settings.dart';
import '../project/user_paths.dart';
import '../reporting/command_failures.dart';
import 'context.dart';
import 'output.dart';

/// The variable telling a `just` started by another that the Flutter
/// question was dealt with already in this run: it neither asks nor warns
/// again.
@internal
const flutterCheckedVariable = 'JUST_CORE_CLI_FLUTTER_CHECKED';

/// What was chosen in each run (a context), by pinned version: asked once.
final _chosen = Expando<Map<String, FlutterSdk?>>();

/// Whether the Flutter question came up in [context]'s run, so the
/// programs it starts don't raise it again ([flutterCheckedVariable]).
@internal
bool flutterChecked(JustContext context) =>
    _chosen[context]?.isNotEmpty ?? false;

/// The Flutter SDK to run in [root] (a project's folder, or where `just`
/// runs) with — of the [version] it pins when there is one, `just.json`'s
/// `flutter` when [version] is null.
///
/// No pin: the SDK [SdkLocator.find] finds, or null. A pin found on this
/// machine ([SdkLocator.installed]): that SDK, without a word. A pin not
/// found: installed when the user said "always" or passed [yes]; else, at
/// a terminal, the user is asked once — yes installs it, "always" also
/// saves that answer, no saves the no (later runs only warn). Without a
/// terminal, or after a no, another SDK is used with a warning that says
/// how to install the pinned one; with no other, a [CommandFailure].
/// [pinnedBy] says who pinned it, for the message (`just.json` when null).
///
/// Asked once per run: later calls in the run get the same answer, and a
/// `just` the run starts doesn't ask again ([flutterCheckedVariable]).
/// [install] installs a version ([installFlutter]; tests pass their own).
@internal
Future<FlutterSdk?> pinnedFlutter(
  JustContext context,
  Output output, {
  required bool yes,
  required String root,
  String? version,
  String? pinnedBy,
  Future<FlutterSdk> Function(String version)? install,
}) async {
  final env = context.environment;
  final pin = version ?? SdkLocator.pinOf(root);
  if (pin == null) return SdkLocator.find(root, environment: env);
  final exact = SdkLocator.installed(pin, projectRoot: root, environment: env);
  if (exact != null) return exact;
  final chosen = _chosen[context] ??= {};
  if (chosen.containsKey(pin)) return chosen[pin];
  final other = await SdkLocator.find(root, environment: env);
  final settled = env[flutterCheckedVariable] == '1';
  final settings = SdkSettings.read(environment: env);
  final where = UserPaths.flutterDir(environment: env);
  final who = pinnedBy ?? 'just.json';
  var download = !settled && (settings.alwaysDownload || yes);
  if (!download && !settled) {
    if (settings.declined.contains(pin)) {
      output.warn(_shortWarning(pin, other, context.invokedAs));
    } else if (!context.interactive) {
      output.warn(
        '${_warning(pin, other, who)} Run `${context.invokedAs} sdk install '
        '$pin` to install it, or pass --yes to install it as part of a run.',
      );
    } else {
      output.info(
        'This project pins Flutter $pin ($who), and it is not on this '
        'machine.',
      );
      context.err.write(
        'Download it? About 2 GB, kept in ${where ?? 'your home folder'}'
        '/$pin  [Y/n/always] ',
      );
      final answer = context.readLine()?.trim().toLowerCase() ?? '';
      if (answer == 'always' || answer == 'a') {
        settings.always().write(environment: env);
        download = true;
      } else if (answer.isEmpty || answer == 'y' || answer == 'yes') {
        download = true;
      } else {
        settings.declining(pin).write(environment: env);
        output.warn(
          '${_warning(pin, other, who)} Install it any time with '
          '`${context.invokedAs} sdk install $pin`.',
        );
      }
    }
  }
  final FlutterSdk? sdk;
  if (download) {
    sdk = await (install ?? (v) => installFlutter(context, output, v))(pin);
  } else {
    if (other == null) {
      throw CommandFailure(
        'This project needs Flutter $pin, and no Flutter was found. Install '
        'it with `${context.invokedAs} sdk install $pin`.',
      );
    }
    sdk = other;
  }
  chosen[pin] = sdk;
  return sdk;
}

/// Installs Flutter [version] for the user, showing how it goes, and
/// forgets a no they gave it. A failed download is a [CommandFailure]
/// saying how to try again.
@internal
Future<FlutterSdk> installFlutter(
  JustContext context,
  Output output,
  String version,
) async {
  final env = context.environment;
  final installer = FlutterInstaller(
    fetcher: HttpFetcher(userAgent: 'just_core_cli/${context.version}'),
    environment: env,
  );
  try {
    final sdk = await installer.install(
      version,
      step: output.step,
      progress: (title) {
        final bar = output.progress(title);
        return (update: bar.update, done: () => bar.done(), fail: bar.fail);
      },
      onWait: output.info,
    );
    final settings = SdkSettings.read(environment: env);
    if (settings.declined.contains(version)) {
      settings.allowing(version).write(environment: env);
    }
    return sdk;
  } on FetchException catch (e) {
    throw CommandFailure(
      'Could not download Flutter $version: ${e.message}'
      '${e.uri == null ? '' : ' (${e.uri})'}. Run '
      '`${context.invokedAs} sdk install $version` to try again; a download '
      'cut short goes on from where it stopped.',
    );
  }
}

String _warning(String pin, FlutterSdk? other, String who) {
  final using = other == null
      ? 'No other Flutter was found either.'
      : 'Using Flutter ${other.flutterVersion ?? '(version unknown)'} '
            'instead.';
  return 'This project pins Flutter $pin ($who), which is not on this '
      'machine. $using Another version may not build the project, or may '
      'run it wrongly.';
}

String _shortWarning(String pin, FlutterSdk? other, String invokedAs) {
  final using = other == null
      ? 'no other was found'
      : 'using Flutter ${other.flutterVersion ?? '(version unknown)'}';
  return 'Flutter $pin, which this project pins, is not installed: $using '
      '(`$invokedAs sdk install $pin` installs it).';
}

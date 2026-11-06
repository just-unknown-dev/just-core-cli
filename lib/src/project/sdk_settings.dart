/// What the user answered about installing Flutter SDKs: `sdks.json` in
/// their settings.
library;

import 'dart:convert';
import 'dart:io';

import '../foundation/json_fields.dart';
import 'file_writes.dart';
import 'user_paths.dart';

/// The user's answers to "Download Flutter X?", kept in `sdks.json` in
/// their settings folder ([UserPaths.configDir]) for every project:
///
/// ```json
/// {"download": "always", "declined": ["3.47.9"]}
/// ```
///
/// Keys this version doesn't know are kept when the file is written again.
final class SdkSettings {
  /// Settings with these answers.
  const SdkSettings({
    this.alwaysDownload = false,
    this.declined = const [],
    this.extra = const {},
  });

  /// The file's name in the settings folder.
  static const fileName = 'sdks.json';

  /// Whether a Flutter version a project pins is downloaded without asking
  /// (the user answered "always").
  final bool alwaysDownload;

  /// The Flutter versions the user said not to download: `just` warns
  /// instead of asking again, until `just sdk install` installs one.
  final List<String> declined;

  /// The file's other keys, written back as they were.
  final Map<String, Object?> extra;

  /// Where the file is: `sdks.json` in the settings folder; null when there
  /// is no settings folder.
  static String? path({Map<String, String>? environment}) {
    final dir = UserPaths.configDir(environment: environment);
    return dir == null ? null : '$dir/$fileName';
  }

  /// The user's settings; the defaults when the file is missing or can't
  /// be read (a broken file is not worth stopping a command for).
  static SdkSettings read({Map<String, String>? environment}) {
    final at = path(environment: environment);
    if (at == null) return const SdkSettings();
    try {
      final file = File(at);
      if (!file.existsSync()) return const SdkSettings();
      final json = JsonFields.parse(file.readAsStringSync());
      return SdkSettings(
        alwaysDownload: json.optString('download') == 'always',
        declined: json.strings('declined'),
        extra: {
          for (final k in json.keys)
            if (k != 'download' && k != 'declined') k: json.raw(k),
        },
      );
    } on JsonFormatException {
      return const SdkSettings();
    } on FormatException {
      return const SdkSettings();
    } on FileSystemException {
      return const SdkSettings();
    }
  }

  /// Saves these settings; false when there is no settings folder or it
  /// can't be written (the answer then holds for this run only).
  bool write({Map<String, String>? environment}) {
    final at = path(environment: environment);
    if (at == null) return false;
    final json = {
      ...extra,
      if (alwaysDownload) 'download': 'always',
      if (declined.isNotEmpty) 'declined': declined,
    };
    try {
      writeTextAtomic(
        File(at),
        '${const JsonEncoder.withIndent('  ').convert(json)}\n',
      );
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// A copy that downloads without asking.
  SdkSettings always() =>
      SdkSettings(alwaysDownload: true, declined: declined, extra: extra);

  /// A copy where [version] was declined.
  SdkSettings declining(String version) => SdkSettings(
    alwaysDownload: alwaysDownload,
    declined: {...declined, version}.toList()..sort(),
    extra: extra,
  );

  /// A copy where [version] is no longer declined.
  SdkSettings allowing(String version) => SdkSettings(
    alwaysDownload: alwaysDownload,
    declined: [
      for (final v in declined)
        if (v != version) v,
    ],
    extra: extra,
  );
}

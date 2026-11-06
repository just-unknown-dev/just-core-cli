/// The Flutter version a kind's plugin pins its projects to, read before
/// the plugin is fetched.
library;

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../foundation/version.dart';
import '../manifests/pubspec_fields.dart';
import '../project/pub/package_config.dart';
import 'http_fetcher.dart';

/// Where a plugin's Flutter pin (`just: flutter:` in its own pubspec,
/// [PubspecFields.flutterPin]) is read from: a checkout of it, pub.dev's
/// copy of its pubspec, or the copy pub resolved in a project.
@internal
abstract final class PluginFlutterPin {
  /// The pin in the pubspec in [folder] (a checkout of the plugin); null
  /// when it pins none or has no pubspec.
  static String? inFolder(String folder) {
    try {
      final file = File('$folder/pubspec.yaml');
      if (!file.existsSync()) return null;
      return PubspecFields.flutterPin(file.readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  /// The pin of [package] as pub resolved it in [projectRoot]; null when
  /// it isn't resolved there or pins none.
  static String? resolvedIn(String projectRoot, String package) {
    final resolved = PackageConfig.read(projectRoot)?.packages[package];
    return resolved == null ? null : inFolder(resolved.rootPath);
  }

  /// The pin of the newest version of [package] that [constraint] allows,
  /// from the package server (`PUB_HOSTED_URL`, else pub.dev), which
  /// serves each version's pubspec as it was published. Null when that
  /// version pins none. Throws [FetchException] when the server can't be
  /// reached or knows no such version.
  static Future<({String version, String? flutter})> onServer(
    HttpFetcher fetcher,
    String package,
    VersionConstraint constraint, {
    Map<String, String>? environment,
  }) async {
    final env = environment ?? Platform.environment;
    final hosted = (env['PUB_HOSTED_URL'] ?? '').trim();
    final server = (hosted.isEmpty ? 'https://pub.dev' : hosted).replaceAll(
      RegExp(r'/+$'),
      '',
    );
    final uri = Uri.parse('$server/api/packages/$package');
    final response = await fetcher.get(
      uri,
      headers: const {'accept': 'application/vnd.pub.v2+json'},
      maxBytes: 16 << 20,
    );
    final json = jsonDecode(utf8.decode(response.body, allowMalformed: true));
    final pubspecs = <Version, Map<Object?, Object?>>{};
    if (json is Map && json['versions'] is List) {
      for (final v in json['versions'] as List) {
        if (v is! Map) continue;
        final version = Version.tryParse('${v['version']}');
        final pubspec = v['pubspec'];
        if (version != null && pubspec is Map) pubspecs[version] = pubspec;
      }
    }
    final best = constraint.bestOf(pubspecs.keys);
    if (best == null) {
      throw FetchException(
        '$server has no version of $package that $constraint allows.',
        uri: uri,
      );
    }
    final just = pubspecs[best]!['just'];
    final flutter = just is Map ? just['flutter'] : null;
    return (
      version: '$best',
      flutter: flutter is String && flutter.trim().isNotEmpty
          ? flutter.trim()
          : null,
    );
  }
}

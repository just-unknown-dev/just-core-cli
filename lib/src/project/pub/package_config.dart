/// What pub resolved: `.dart_tool/package_config.json`.
library;

import 'dart:io';

import '../../foundation/paths.dart';
import '../../foundation/version.dart';
import '../../manifests/pubspec_fields.dart';
import 'pub_files.dart';

/// A package pub resolved, and where it is on disk.
final class ResolvedPackage {
  /// [name] at [rootPath].
  const ResolvedPackage(this.name, this.rootPath, this.libPath);

  /// The package's name.
  final String name;

  /// Its folder, absolute, with `/` between parts.
  final String rootPath;

  /// Its `lib/` folder, absolute.
  final String libPath;

  /// Whether it lives in pub's shared cache, where nothing may be edited.
  bool get isInPubCache => inPubCache();

  /// The version its pubspec declares, or null when it declares none (or
  /// it can't be read, or isn't a version).
  Version? get version {
    final v = declaredVersion;
    return v == null ? null : Version.tryParse(v);
  }

  /// The `version:` its pubspec declares, as written (quotes taken off);
  /// null when it declares none or it can't be read.
  String? get declaredVersion {
    try {
      final pubspec = File('$rootPath/pubspec.yaml');
      if (!pubspec.existsSync()) return null;
      return PubspecFields.version(pubspec.readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  /// Whether it lives in pub's shared cache: the default one, or the one
  /// `PUB_CACHE` names in [environment] (this process's by default).
  bool inPubCache({Map<String, String>? environment}) {
    final p = rootPath.toLowerCase();
    if (p.contains('/pub/cache/') || p.contains('/.pub-cache/')) return true;
    final set = (environment ?? Platform.environment)['PUB_CACHE']?.trim();
    if (set == null || set.isEmpty) return false;
    final cache = normalPath(Directory(set).absolute.path);
    final ignoreCase = Platform.isWindows || Platform.isMacOS;
    final root = ignoreCase ? p : rootPath;
    final prefix = ignoreCase ? '${cache.toLowerCase()}/' : '$cache/';
    return root.startsWith(prefix);
  }
}

/// `.dart_tool/package_config.json`: every package in the resolution and
/// its folder, plus the Flutter SDK that resolved it.
final class PackageConfig {
  const PackageConfig._(
    this.root,
    this.packages,
    this.flutterRoot,
    this.flutterVersion,
  );

  /// The project's config, or null when pub has not run. For a member of a
  /// pub workspace (`resolution: workspace`) it is the workspace's.
  static PackageConfig? read(String projectRoot) {
    final file = resolvedPubFile(projectRoot, 'package_config.json');
    if (file == null) return null;
    final json = readJsonFile(file);
    if (json is! Map) return null;
    final base = file.parent.absolute.uri;
    final packages = <String, ResolvedPackage>{};
    for (final p in jsonList(json['packages'])) {
      if (p is! Map) continue;
      final name = p['name'];
      final rootUri = p['rootUri'];
      if (name is! String || rootUri is! String) continue;
      final root = base.resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/');
      final packageUri = p['packageUri'];
      final lib = root.resolve(packageUri is String ? packageUri : 'lib/');
      packages[name] = ResolvedPackage(name, pathOfUri(root), pathOfUri(lib));
    }
    final flutterRoot = json['flutterRoot'];
    return PackageConfig._(
      pathOfUri(base.resolve('../')),
      packages,
      flutterRoot is String ? pathOfUri(Uri.parse(flutterRoot)) : null,
      json['flutterVersion'] is String
          ? json['flutterVersion'] as String
          : null,
    );
  }

  /// The folder pub resolved in, with `/` between parts: the project
  /// itself, or — for a member of a pub workspace — the workspace's root.
  /// Its `pubspec.lock` is the one that goes with these packages.
  final String root;

  /// The resolved packages, by name.
  final Map<String, ResolvedPackage> packages;

  /// The Flutter SDK folder that ran pub, when it was Flutter's.
  final String? flutterRoot;

  /// That SDK's version.
  final String? flutterVersion;
}

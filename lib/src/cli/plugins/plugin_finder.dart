/// Finding plugins: among a project's packages, and those activated
/// globally.
library;

import 'dart:convert';
import 'dart:io';

import '../../foundation/json_fields.dart';
import '../../foundation/paths.dart';
import '../../manifests/plugin_manifest.dart';
import '../../project/just_project.dart';
import '../../project/pub/package_config.dart';
import 'plugin.dart';
import 'plugin_trust.dart';

/// Finds plugins: in the project's packages, and among the packages
/// activated globally.
abstract final class PluginFinder {
  /// The plugins among [project]'s resolved packages (none before
  /// `pub get`), each with its source from the `pubspec.lock` beside the
  /// resolution — the project's, or its pub workspace's. A package with a
  /// broken manifest is left out and named in [problems].
  static List<Plugin> inProject(JustProject project, {List<String>? problems}) {
    final config = PackageConfig.read(project.root);
    if (config == null) return const [];
    final sourceOf = _sources(project, config);
    return _from(
      [for (final p in config.packages.values) (p, sourceOf(p))],
      PluginScope.project,
      problems,
    );
  }

  /// Where pub got the package [name] that [project] resolved, as
  /// [inProject] reads it for a plugin; null when the project has no such
  /// package (or pub has not run in it).
  static PluginSource? sourceOf(JustProject project, String name) {
    final config = PackageConfig.read(project.root);
    final package = config?.packages[name];
    if (config == null || package == null) return null;
    return _sources(project, config)(package);
  }

  /// How a resolved package's source is read for [project]: from the
  /// `pubspec.lock` beside its resolution ([config]); the project itself
  /// and the members of its pub workspace as folders; a community item the
  /// Asset Store copied in as [PluginSourceKind.store]; and every other
  /// folder with whether it is a checkout of its own
  /// ([PluginTrust.isCheckout]).
  static PluginSource Function(ResolvedPackage) _sources(
    JustProject project,
    PackageConfig config,
  ) {
    final lock = PluginSource.readLock('${config.root}/pubspec.lock');
    final resolvedIn = JustProject(config.root);
    final installed = storeInstalled(project.root);
    final vouched = storeOfficial(project.root);
    PluginSource lockedSourceOf(ResolvedPackage p) {
      // The project itself is a local folder, whatever the lock says.
      if (samePath(p.rootPath, project.root)) {
        return PluginSource(PluginSourceKind.path, path: project.root);
      }
      final locked = lock[p.name];
      if (locked != null) return locked;
      // Not in the lock, yet inside the folder pub resolved in: the
      // workspace's root or one of its members, which no lock lists.
      return resolvedIn.relativeOf(p.rootPath) != null
          ? PluginSource(PluginSourceKind.path, path: p.rootPath)
          : PluginSource.unknown;
    }

    return (p) {
      final source = lockedSourceOf(p);
      final path = source.path;
      if (source.kind != PluginSourceKind.path || path == null) return source;
      // A community item the store copied in is a folder too, yet nobody
      // vouches for it: an ecosystem name doesn't make it one of ours.
      if (installed.any((f) => JustProject(f).relativeOf(path) != null)) {
        return PluginSource(PluginSourceKind.store, path: path);
      }
      return PluginSource(
        PluginSourceKind.path,
        path: path,
        isCheckout:
            vouched.any((f) => JustProject(f).relativeOf(path) != null) ||
            PluginTrust.isCheckout(path, project.root),
      );
    };
  }

  /// The Asset Store's lockfile, in a project's root.
  static const String storeLockFile = 'just_store.lock.json';

  /// The folders of the community items the Asset Store installed into the
  /// project at [root], as its [storeLockFile] lists them: every copied-in
  /// item it doesn't record as official. When that file can't be read,
  /// every folder the store installs into (`plugins/`, `packages/`).
  static List<String> storeInstalled(String root) =>
      _storeVendored(root, official: false) ??
      [_folderIn(root, 'plugins'), _folderIn(root, 'packages')];

  /// The folders of the items the Asset Store installed into the project at
  /// [root] as the ecosystem's own, as its [storeLockFile] records them;
  /// none when that file can't be read.
  static List<String> storeOfficial(String root) =>
      _storeVendored(root, official: true) ?? const [];

  /// The folders of the copied-in items [storeLockFile] lists, the
  /// [official] ones or the others; null when it can't be read.
  static List<String>? _storeVendored(String root, {required bool official}) {
    final file = File('$root/$storeLockFile');
    if (!file.existsSync()) return const [];
    try {
      final items = (jsonDecode(file.readAsStringSync()) as Map)['items'];
      if (items == null) return const [];
      return [
        for (final item in (items as Map).values)
          if (item is Map &&
              item['origin'] == 'vendored' &&
              (item['official'] == true) == official &&
              item['path'] is String)
            _folderIn(root, item['path'] as String),
      ];
    } on Object {
      return null;
    }
  }

  static String _folderIn(String root, String relative) => normalPath(
    Directory('$root/$relative').absolute.uri.normalizePath().toFilePath(),
  );

  /// The plugins activated with `dart pub global activate`, from pub's
  /// cache ([pubCache], or the default for this machine) — from pub.dev or
  /// git (`global_packages/<name>/.dart_tool/package_config.json`), or from
  /// a folder (`--source path`, whose `pubspec.lock` names the folder).
  static List<Plugin> global({
    String? pubCache,
    Map<String, String>? environment,
    List<String>? problems,
  }) {
    final cache = pubCache ?? pubCacheDir(environment: environment);
    if (cache == null) return const [];
    final root = Directory('$cache/global_packages');
    if (!root.existsSync()) return const [];
    final found = <(ResolvedPackage, PluginSource)>[];
    for (final d in root.listSync().whereType<Directory>()) {
      final name = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
      final lock = PluginSource.readLock('${d.path}/pubspec.lock');
      var source = lock[name] ?? PluginSource.unknown;
      if (source.kind == PluginSourceKind.path) {
        // The user activated this folder themselves: their own checkout.
        source = PluginSource(
          PluginSourceKind.path,
          path: source.path,
          isCheckout: true,
        );
      }
      var own = PackageConfig.read(d.path)?.packages[name];
      if (own == null &&
          source.kind == PluginSourceKind.path &&
          source.path != null) {
        own = ResolvedPackage(name, source.path!, '${source.path}/lib');
      }
      if (own != null) found.add((own, source));
    }
    return _from(found, PluginScope.global, problems);
  }

  static List<Plugin> _from(
    Iterable<(ResolvedPackage, PluginSource)> packages,
    PluginScope scope,
    List<String>? problems,
  ) {
    final out = <Plugin>[];
    for (final (p, source) in packages) {
      final file = File('${p.rootPath}/${PluginManifest.fileName}');
      if (!file.existsSync()) continue;
      try {
        out.add(
          Plugin(
            package: p.name,
            root: p.rootPath,
            manifest: PluginManifest.parse(file.readAsStringSync()),
            scope: scope,
            source: source,
          ),
        );
      } on JsonFormatException catch (e) {
        problems?.add('${p.name}: ${e.inFile(PluginManifest.fileName)}');
      } on FileSystemException catch (e) {
        // Not UTF-8, or unreadable: the plugin is left out, not the run.
        problems?.add(
          '${p.name}: ${PluginManifest.fileName} could not be read '
          '(${e.message}).',
        );
      }
    }
    out.sort((a, b) => a.package.compareTo(b.package));
    return out;
  }

  /// Pub's cache folder: `PUB_CACHE`, else `%LOCALAPPDATA%\Pub\Cache` on
  /// Windows and `~/.pub-cache` elsewhere.
  static String? pubCacheDir({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final set = env['PUB_CACHE'];
    if (set != null && set.isNotEmpty) return normalPath(set);
    if (Platform.isWindows) {
      final local = env['LOCALAPPDATA'];
      return local == null ? null : '${normalPath(local)}/Pub/Cache';
    }
    final home = env['HOME'];
    return home == null ? null : '$home/.pub-cache';
  }
}

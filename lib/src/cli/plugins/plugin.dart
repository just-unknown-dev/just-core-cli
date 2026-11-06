/// Plugins: packages that add commands to `just`, and where pub got them.
library;

import 'dart:convert';
import 'dart:io';

import '../../foundation/paths.dart';
import '../../manifests/plugin_manifest.dart';
import '../../manifests/pubspec_fields.dart';
import 'plugin_trust.dart';

/// Where a plugin was found.
enum PluginScope {
  /// One of the project's packages, at the version the project resolved.
  project,

  /// A package activated with `dart pub global activate`.
  global,
}

/// What kind of source pub got a package from.
enum PluginSourceKind {
  /// A folder on this machine (a `path` dependency).
  path,

  /// A git repository.
  git,

  /// A package server: pub.dev, or another.
  hosted,

  /// An SDK (`sdk: flutter`).
  sdk,

  /// A folder the Asset Store copied a community item into: a `path`
  /// dependency nobody vouches for.
  store,

  /// A source no lockfile names, or one this version doesn't know.
  unknown;

  /// The kind a `pubspec.lock` names as [source] (`path`, `git`, `hosted`,
  /// `sdk`); [unknown] for anything else.
  static PluginSourceKind fromLock(String? source) => switch (source) {
    'path' => path,
    'git' => git,
    'hosted' => hosted,
    'sdk' => sdk,
    _ => unknown,
  };
}

/// Where pub got a plugin's package from, as the `pubspec.lock` that
/// resolved it says.
final class PluginSource {
  /// A package from [kind], at [url] (git and hosted) or [path] (path and
  /// store, absolute). For a path, [isCheckout] says whether its folder is
  /// a checkout of its own ([PluginTrust.isCheckout]).
  const PluginSource(this.kind, {this.url, this.path, this.isCheckout = false});

  /// A package whose source no lockfile names.
  static const PluginSource unknown = PluginSource(PluginSourceKind.unknown);

  /// What kind of source it is.
  final PluginSourceKind kind;

  /// The repository (git) or the package server (hosted).
  final String? url;

  /// The package's folder, for a path source: absolute, `/` between parts.
  final String? path;

  /// For a [PluginSourceKind.path] source: whether the folder is a local
  /// checkout of its own — not something that came with the project, as a
  /// folder of a cloned repository does ([PluginTrust.isCheckout]). Always
  /// false for any other kind.
  final bool isCheckout;

  /// Whether it comes from the ecosystem itself: a local checkout
  /// ([isCheckout]) or the ecosystem's own GitHub repositories
  /// ([PluginTrust.isEcosystemRepository]). pub.dev counts only for the
  /// names the ecosystem has published there ([PluginTrust.onPubDev]);
  /// see [PluginTrust.isOfficial].
  bool get isEcosystem =>
      (kind == PluginSourceKind.path && isCheckout) ||
      (kind == PluginSourceKind.git &&
          url != null &&
          PluginTrust.isEcosystemRepository(url!));

  /// Whether it comes from pub.dev itself ([PluginTrust.isPubDev]).
  bool get isPubDev =>
      kind == PluginSourceKind.hosted &&
      url != null &&
      PluginTrust.isPubDev(url!);

  /// Every package's source in the `pubspec.lock` at [lockPath], by name;
  /// empty when there is none. A relative path is read from the lockfile's
  /// folder.
  static Map<String, PluginSource> readLock(String lockPath) {
    final file = File(lockPath);
    if (!file.existsSync()) return const {};
    final String text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException {
      return const {};
    }
    final base = normalPath(file.absolute.parent.path);
    final out = <String, PluginSource>{};
    String? name;
    String? kind, url, path;
    var relative = false;
    var inPackages = false;
    var inDescription = false;

    void flush() {
      if (name == null) return;
      var where = path;
      if (where != null && relative && !File(where).isAbsolute) {
        where = '$base/$where';
      }
      out[name!] = PluginSource(
        PluginSourceKind.fromLock(kind),
        url: url,
        path: where == null
            ? null
            : normalPath(
                Directory(where).absolute.uri.normalizePath().toFilePath(),
              ),
      );
      name = kind = url = path = null;
      relative = false;
    }

    final line = RegExp(r'^( *)([A-Za-z0-9_.-]+):\s*(.*)$');
    for (final raw in const LineSplitter().convert(text)) {
      if (raw.trim().isEmpty || raw.trimLeft().startsWith('#')) continue;
      final m = line.firstMatch(raw.trimRight());
      if (m == null) continue;
      final indent = m.group(1)!.length;
      final key = m.group(2)!;
      final value = _unquote(m.group(3)!);
      if (indent == 0) {
        flush();
        inPackages = key == 'packages';
        continue;
      }
      if (!inPackages) continue;
      if (indent == 2) {
        flush();
        name = key;
        inDescription = false;
      } else if (indent == 4) {
        inDescription = key == 'description' && value.isEmpty;
        if (key == 'source') kind = value;
      } else if (indent == 6 && inDescription) {
        switch (key) {
          case 'url':
            url = value;
          case 'path':
            path = value;
          case 'relative':
            relative = value == 'true';
        }
      }
    }
    flush();
    return out;
  }

  static String _unquote(String value) {
    final v = value.trim();
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
      return v
          .substring(1, v.length - 1)
          .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1)!);
    }
    if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) {
      return v.substring(1, v.length - 1).replaceAll("''", "'");
    }
    return v;
  }
}

/// A package that adds commands to `just`.
final class Plugin {
  /// The plugin [package] in [root], adding what [manifest] says, from
  /// [source].
  const Plugin({
    required this.package,
    required this.root,
    required this.manifest,
    required this.scope,
    this.source = PluginSource.unknown,
  });

  /// The package's name.
  final String package;

  /// The package's folder.
  final String root;

  /// What it adds.
  final PluginManifest manifest;

  /// Where it was found.
  final PluginScope scope;

  /// Where pub got it from.
  final PluginSource source;

  /// The package's version, from its pubspec; null when it has none.
  String? get version {
    try {
      final f = File('$root/pubspec.yaml');
      return f.existsSync()
          ? PubspecFields.version(f.readAsStringSync())
          : null;
    } on FileSystemException {
      return null;
    }
  }
}

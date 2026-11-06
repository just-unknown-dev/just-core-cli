/// Which plugins may run without asking, and the ones a user allowed.
library;

import 'dart:convert';
import 'dart:io';

import '../../foundation/paths.dart';
import '../../project/file_writes.dart';
import '../../project/just_project.dart';
import '../../project/user_paths.dart';
import 'plugin.dart';
import 'plugin_finder.dart';

/// Which plugins may run without asking.
///
/// A plugin is code from a package, run on the user's machine. The Just
/// ecosystem's own packages ([official]) run without asking when they
/// come from a local checkout ([isCheckout]) or the ecosystem's GitHub
/// repositories ([PluginSource.isEcosystem]), or from pub.dev under a name
/// in [onPubDev]. Any other plugin asks once, and the answer is kept: in
/// the project's `just.json` (`plugins.allowed`), or for every project in
/// the user's [UserPluginAllowList]. That includes an official name from
/// pub.dev that isn't in [onPubDev] (until the ecosystem publishes it,
/// anyone could), one from another package server or someone else's
/// repository, and a folder that came with the project — a cloned
/// repository's own folder can carry any name. `--yes` never allows a
/// plugin.
///
/// The same rule decides whether `just` hands a run over to the
/// just_core_cli a project pins (`runJust`): that is code the project
/// chose, too.
///
/// A name goes into [onPubDev] in the just_core_cli release that goes out
/// with that package's first publication, and the package is published
/// right after it: a plugin depends on just_core_cli, so it can't go
/// first.
abstract final class PluginTrust {
  /// The ecosystem's own packages. Exact names — another package called
  /// `just_something` is asked about like any other.
  static const Set<String> official = {
    'just_asset_store',
    'just_audio_engine',
    'just_box_2d',
    'just_core_cli',
    'just_colours',
    'just_dart',
    'just_debugger',
    'just_deflate',
    'just_editor_core',
    'just_game_engine',
    'just_game_engine_cli',
    'just_game_engine_editor',
    'just_game_engine_formats',
    'just_game_services',
    'just_gamepads',
    'just_graphics_engine',
    'just_input_editor',
    'just_inputs',
    'just_jolt',
    'just_physics_engine',
    'just_platformer_kit',
    'just_sprite_editor',
    'just_third_person_kit',
    'just_tiled',
    'just_ui_editor',
    'just_world_builder_kit',
    'just_zstd',
  };

  /// The GitHub account the ecosystem's repositories are in.
  static const String ecosystemOwner = 'just-unknown-dev';

  /// The [official] names the ecosystem publishes on pub.dev, from its own
  /// publisher: from there they are trusted too. Each is published right
  /// after the just_core_cli release that first lists it
  /// (just_game_engine_cli after 0.1.0, just_asset_store after 0.1.1), or
  /// was there before it (just_core_cli itself); no other name belongs
  /// here, as any other could be anyone's on pub.dev.
  static const Set<String> onPubDev = {
    'just_asset_store',
    'just_core_cli',
    'just_game_engine_cli',
  };

  /// Whether [plugin] is one of the ecosystem's own: an [official] name
  /// from a local checkout or the ecosystem's repositories, or an
  /// [onPubDev] name from pub.dev.
  static bool isOfficial(Plugin plugin) =>
      isOfficialSource(plugin.package, plugin.source);

  /// Whether the package [name] from [source] is one of the ecosystem's
  /// own, as [isOfficial] reads a plugin.
  static bool isOfficialSource(String name, PluginSource source) =>
      official.contains(name) &&
      (source.isEcosystem || (source.isPubDev && onPubDev.contains(name)));

  /// Whether the package folder [path] is a local checkout of its own, and
  /// not something that came with the project at [projectRoot] — a folder
  /// of the repository someone cloned, whatever its name.
  ///
  /// The project's repository is the nearest folder at or above
  /// [projectRoot] holding a `.git` (a folder, or the file of a worktree or
  /// submodule). [path] is a checkout when it is:
  /// - the root of a git repository of its own — a `.git` folder, which no
  ///   commit can carry (a submodule's `.git` is a file, and came with the
  ///   project) — other than the project's; or
  /// - outside the project's repository, when the project is in one.
  ///
  /// So the ecosystem's own workspace, where `packages/` and `plugins/` are
  /// checkouts of their own beside or inside a template, is trusted as it
  /// is; a cloned project's `tool/just_core_cli` is not, nor is the project
  /// itself, nor anything in a project that is in no repository (a
  /// download) unless it is a repository of its own. ([PluginFinder] also
  /// counts an item the Asset Store installed as official, as its
  /// `just_store.lock.json` records: the project's own say, as its
  /// `plugins.allowed` is.)
  static bool isCheckout(String path, String projectRoot) {
    final package = resolveDots(Directory(path).absolute.path);
    final mine = _repositoryOf(projectRoot);
    if (FileSystemEntity.isDirectorySync('$package/.git')) {
      return mine == null || !samePath(package, mine);
    }
    return mine != null && JustProject(mine).relativeOf(package) == null;
  }

  /// The nearest folder at or above [folder] holding a `.git` (a folder or
  /// a file); null when there is none.
  static String? _repositoryOf(String folder) {
    var dir = resolveDots(Directory(folder).absolute.path);
    while (true) {
      if (FileSystemEntity.typeSync('$dir/.git') !=
          FileSystemEntityType.notFound) {
        return dir;
      }
      final up = resolveDots(Directory(dir).parent.path);
      if (up == dir) return null;
      dir = up;
    }
  }

  /// Whether [plugin] may run without asking, given the [allowed] list.
  static bool trusted(Plugin plugin, Iterable<String> allowed) =>
      isOfficial(plugin) || allowed.contains(plugin.package);

  /// Whether the package server [url] is pub.dev itself (`https://pub.dev`).
  static bool isPubDev(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'pub.dev' &&
        !uri.hasPort &&
        uri.pathSegments.every((s) => s.isEmpty);
  }

  /// Whether the git [url] is one of [ecosystemOwner]'s repositories on
  /// github.com (`https://`, `ssh://` or `git@github.com:`).
  static bool isEcosystemRepository(String url) {
    final scp = RegExp(r'^[\w.-]+@github\.com:([^/]+)/').firstMatch(url);
    if (scp != null) return scp.group(1)!.toLowerCase() == ecosystemOwner;
    final uri = Uri.tryParse(url);
    if (uri == null || !const {'https', 'ssh'}.contains(uri.scheme)) {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host != 'github.com' && host != 'www.github.com') return false;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    return segments.length >= 2 &&
        segments.first.toLowerCase() == ecosystemOwner;
  }
}

/// The global plugins this user allowed: `plugins.json` in the tool's
/// settings folder ([UserPaths.configDir]), `{"allowed": ["my_tools"]}`.
abstract final class UserPluginAllowList {
  /// The file's path, or null when there is no settings folder.
  static String? path({Map<String, String>? environment}) {
    final dir = UserPaths.configDir(environment: environment);
    return dir == null ? null : '$dir/plugins.json';
  }

  /// The allowed packages; empty when there is no file or it is broken.
  static List<String> read({Map<String, String>? environment}) {
    final p = path(environment: environment);
    if (p == null || !File(p).existsSync()) return const [];
    try {
      final json = jsonDecode(File(p).readAsStringSync());
      final allowed = json is Map ? json['allowed'] : null;
      return allowed is List
          ? [
              for (final a in allowed)
                if (a is String) a,
            ]
          : const [];
    } on FormatException {
      return const [];
    } on FileSystemException {
      return const [];
    }
  }

  /// Adds [package] to the list. Throws [StateError] when there is no
  /// settings folder.
  static void add(String package, {Map<String, String>? environment}) {
    final p = path(environment: environment);
    if (p == null) {
      throw StateError('No settings folder: HOME or APPDATA is not set.');
    }
    final allowed = {...read(environment: environment), package}.toList()
      ..sort();
    writeTextAtomic(
      File(p),
      '${const JsonEncoder.withIndent('  ').convert({'allowed': allowed})}\n',
    );
  }
}

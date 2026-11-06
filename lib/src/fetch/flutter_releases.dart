/// Flutter's own list of its releases: where each one's archive is, and
/// its SHA-256.
library;

import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:meta/meta.dart';

import 'http_fetcher.dart';

/// One Flutter release for one system, as Flutter's releases list
/// (`releases_<os>.json`) describes it.
@internal
final class FlutterRelease {
  /// A release of [version] on [channel], whose archive is at [archive]
  /// under [baseUrl], with the SHA-256 [sha256], for the [arch] its Dart
  /// SDK runs on.
  const FlutterRelease({
    required this.version,
    required this.channel,
    required this.archive,
    required this.sha256,
    required this.arch,
    required this.baseUrl,
    this.dartVersion,
  });

  /// The Flutter version: `3.47.9`.
  final String version;

  /// `stable`, `beta` or `dev`.
  final String channel;

  /// The archive's path under [baseUrl]:
  /// `stable/windows/flutter_windows_3.47.9-stable.zip`.
  final String archive;

  /// The archive's SHA-256, in hex.
  final String sha256;

  /// The CPU its Dart SDK is built for: `x64` or `arm64`.
  final String arch;

  /// Where the archives are.
  final String baseUrl;

  /// The Dart SDK it ships.
  final String? dartVersion;

  /// Where the archive is downloaded from.
  Uri get url => Uri.parse('$baseUrl/$archive');

  /// The archive's file name.
  String get fileName => archive.split('/').last;
}

/// Flutter's releases lists: one per system, under Google's storage or the
/// mirror `FLUTTER_STORAGE_BASE_URL` names (as Flutter's own tool uses it).
@internal
abstract final class FlutterReleases {
  /// Where Flutter keeps its releases unless a mirror is set.
  static const defaultStorage = 'https://storage.googleapis.com';

  /// The variable naming a mirror of [defaultStorage].
  static const storageVariable = 'FLUTTER_STORAGE_BASE_URL';

  /// The folder of the releases, under the storage [environment] names.
  static String releasesBase({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final mirror = env[storageVariable]?.trim() ?? '';
    final storage = mirror.isEmpty ? defaultStorage : mirror;
    return '${storage.replaceAll(RegExp(r'/+$'), '')}'
        '/flutter_infra_release/releases';
  }

  /// The address of [os]'s list (`windows`, `macos` or `linux`).
  static Uri listFor(String os, {Map<String, String>? environment}) =>
      Uri.parse('${releasesBase(environment: environment)}/releases_$os.json');

  /// The system's name in the lists, for this machine; null when Flutter
  /// publishes no list for it.
  static String? get thisSystem => Platform.isWindows
      ? 'windows'
      : Platform.isMacOS
      ? 'macos'
      : Platform.isLinux
      ? 'linux'
      : null;

  /// This machine's CPU as the lists name it: `x64` or `arm64`; null for
  /// any other.
  static String? get thisArch => switch (Abi.current()) {
    Abi.windowsX64 || Abi.macosX64 || Abi.linuxX64 => 'x64',
    Abi.windowsArm64 || Abi.macosArm64 || Abi.linuxArm64 => 'arm64',
    _ => null,
  };

  /// The releases in [text], a releases list, with their archives under
  /// [baseUrl] (the list's own `base_url` when null). Entries missing a
  /// field are left out.
  static List<FlutterRelease> parse(String text, {String? baseUrl}) {
    final json = jsonDecode(text);
    if (json is! Map) return const [];
    final base =
        baseUrl ??
        (json['base_url'] is String ? json['base_url'] as String : null);
    final list = json['releases'];
    if (base == null || list is! List) return const [];
    return [
      for (final r in list)
        if (r is Map &&
            r['version'] is String &&
            r['channel'] is String &&
            r['archive'] is String &&
            r['sha256'] is String)
          FlutterRelease(
            version: r['version'] as String,
            channel: r['channel'] as String,
            archive: r['archive'] as String,
            sha256: r['sha256'] as String,
            // Older entries name no arch: they are x64.
            arch: r['dart_sdk_arch'] is String
                ? r['dart_sdk_arch'] as String
                : 'x64',
            dartVersion: r['dart_sdk_version'] as String?,
            baseUrl: base,
          ),
    ];
  }

  /// The release of [version] for [arch] in [releases]: the stable one,
  /// else one from another channel; null when there is none.
  static FlutterRelease? pick(
    List<FlutterRelease> releases,
    String version, {
    required String arch,
  }) {
    final matching = [
      for (final r in releases)
        if (r.version == version && r.arch == arch) r,
    ];
    return matching.where((r) => r.channel == 'stable').firstOrNull ??
        matching.firstOrNull;
  }

  /// Fetches this system's list with [fetcher] and picks [version] for this
  /// machine's CPU; null when there is no archive for it (an arm64 Windows
  /// or Linux machine: Flutter publishes none). Throws [FetchException]
  /// when the list can't be fetched.
  static Future<FlutterRelease?> find(
    HttpFetcher fetcher,
    String version, {
    Map<String, String>? environment,
  }) async {
    final os = thisSystem;
    final arch = thisArch;
    if (os == null || arch == null) return null;
    final response = await fetcher.get(
      listFor(os, environment: environment),
      maxBytes: 16 << 20,
    );
    final mirror = (environment ?? Platform.environment)[storageVariable];
    final releases = parse(
      utf8.decode(response.body, allowMalformed: true),
      // A mirror's list may still name Google's storage: the archives come
      // from the mirror too.
      baseUrl: mirror == null || mirror.trim().isEmpty
          ? null
          : releasesBase(environment: environment),
    );
    return pick(releases, version, arch: arch);
  }
}

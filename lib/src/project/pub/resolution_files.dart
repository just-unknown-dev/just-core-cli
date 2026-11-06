/// The files `pub get` writes in a project.
library;

import '../just_project.dart';

/// The files `pub get` (and `flutter pub get`) writes in a project: what a
/// change that runs it backs up first, so a rollback puts the old
/// resolution back whole — the lock, the package config and graph,
/// Flutter's plugin lists, and each platform's generated plugin registrant
/// — and the next build doesn't link plugins the restored packages don't
/// have.
abstract final class ResolutionFiles {
  /// pub's own: the lockfile, and what `.dart_tool/` says it resolved.
  static const List<String> pub = [
    'pubspec.lock',
    '.dart_tool/package_config.json',
    '.dart_tool/package_graph.json',
  ];

  /// Flutter's lists of the resolved packages' native plugins.
  static const List<String> flutter = [
    '.flutter-plugins',
    '.flutter-plugins-dependencies',
  ];

  /// The plugin registrants `flutter pub get` generates in each platform's
  /// folder.
  static const List<String> registrants = [
    'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java',
    'ios/Runner/GeneratedPluginRegistrant.h',
    'ios/Runner/GeneratedPluginRegistrant.m',
    'linux/flutter/generated_plugin_registrant.cc',
    'linux/flutter/generated_plugin_registrant.h',
    'linux/flutter/generated_plugins.cmake',
    'macos/Flutter/GeneratedPluginRegistrant.swift',
    'windows/flutter/generated_plugin_registrant.cc',
    'windows/flutter/generated_plugin_registrant.h',
    'windows/flutter/generated_plugins.cmake',
  ];

  /// The files a `pub get` in [project] may write: [pub] and [flutter],
  /// and the [registrants] of each platform folder the project has.
  ///
  /// In a pub workspace member, pub writes the lock and the package config
  /// in the workspace's root, outside the project: those are not here, and
  /// a rollback brings them back by fetching again (`pub get --offline`).
  static List<String> of(JustProject project) => [
    ...pub,
    ...flutter,
    for (final r in registrants)
      if (project.dir(r.substring(0, r.indexOf('/'))).existsSync()) r,
  ];
}

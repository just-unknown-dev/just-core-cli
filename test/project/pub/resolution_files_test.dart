// The files a pub get writes, as a change backs them up.

@TestOn('vm')
library;

import 'dart:io';

import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

void main() {
  test("pub's and Flutter's files always; the registrants of each platform "
      'folder the project has', () {
    final tmp = Directory.systemTemp.createTempSync('just_resolution_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final project = JustProject(tmp.path);
    Directory('${tmp.path}/windows').createSync();
    Directory('${tmp.path}/macos').createSync();
    final files = ResolutionFiles.of(project);
    expect(files, containsAll(ResolutionFiles.pub));
    expect(files, containsAll(ResolutionFiles.flutter));
    expect(files, contains('windows/flutter/generated_plugins.cmake'));
    expect(files, contains('macos/Flutter/GeneratedPluginRegistrant.swift'));
    expect(files.where((f) => f.startsWith('linux/')), isEmpty);
    expect(files.where((f) => f.startsWith('android/')), isEmpty);
  });
}

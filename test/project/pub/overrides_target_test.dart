// Which file pub reads its overrides from, and whether git ignores it.

@TestOn('vm')
library;

import 'dart:io';

import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late JustProject project;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('just_overrides_');
    project = JustProject(tmp.path);
    project.file('pubspec.yaml').writeAsStringSync('name: game\n');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('a .gitignore read as git reads it', () {
    bool ignores(String text, [String path = 'pubspec_overrides.yaml']) =>
        OverridesTarget.ignoredBy(text, path);

    test('by name, anchored, or at any depth', () {
      expect(ignores('pubspec_overrides.yaml\n'), isTrue);
      expect(ignores('/pubspec_overrides.yaml\n'), isTrue);
      expect(ignores('**/pubspec_overrides.yaml\n'), isTrue);
      expect(
        ignores('pubspec_overrides.yaml\n', 'app/pubspec_overrides.yaml'),
        isTrue,
      );
      expect(
        ignores('/pubspec_overrides.yaml\n', 'app/pubspec_overrides.yaml'),
        isFalse,
      );
    });

    test('with wildcards', () {
      expect(ignores('*_overrides.yaml\n'), isTrue);
      expect(ignores('pubspec_override?.yaml\n'), isTrue);
      expect(ignores('pubspec_[a-z]verrides.yaml\n'), isTrue);
      expect(ignores('*.yml\n'), isFalse);
    });

    test('a folder ignores what is in it; a folder pattern is no file', () {
      expect(ignores('build/\n', 'build/app.so'), isTrue);
      expect(ignores('/build\n', 'build/app.so'), isTrue);
      expect(ignores('pubspec_overrides.yaml/\n'), isFalse);
      expect(ignores('**/gen/\n', 'lib/gen/x.dart'), isTrue);
    });

    test('the last matching line decides, comments and blanks aside', () {
      expect(ignores('*.yaml\n!pubspec_overrides.yaml\n'), isFalse);
      expect(ignores('!pubspec_overrides.yaml\n*.yaml\n'), isTrue);
      expect(ignores('# pubspec_overrides.yaml\n\n'), isFalse);
      expect(ignores('\r\n/pubspec_overrides.yaml\r\n'), isTrue);
    });
  });

  test(
    "isGitIgnored reads the project's .gitignore where git can't tell",
    () async {
      // Not in a repository: git can't say, so the file does.
      project.file('.gitignore').writeAsStringSync('/*_overrides.yaml\n');
      expect(
        await OverridesTarget.isGitIgnored(project, 'pubspec_overrides.yaml'),
        isTrue,
      );
      project.file('.gitignore').writeAsStringSync('build/\n');
      expect(
        await OverridesTarget.isGitIgnored(project, 'pubspec_overrides.yaml'),
        isFalse,
      );
    },
  );

  test('detect: the pubspec without an overrides file; the overrides file, '
      "and the pubspec too when git ignores it", () async {
    expect((await OverridesTarget.detect(project)).files, ['pubspec.yaml']);
    project.file('pubspec_overrides.yaml').writeAsStringSync('');
    expect((await OverridesTarget.detect(project)).files, [
      'pubspec_overrides.yaml',
    ]);
    project.file('.gitignore').writeAsStringSync('pubspec_overrides.yaml\n');
    final target = await OverridesTarget.detect(project);
    expect(target.active, 'pubspec_overrides.yaml');
    expect(target.mirror, 'pubspec.yaml');
  });
}

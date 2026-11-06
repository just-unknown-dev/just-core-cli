// Local checkouts of the ecosystem's packages, found in folders.

@TestOn('vm')
library;

import 'dart:io';

import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('just_links_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Directory folder(String path, List<String> packages) {
    final dir = Directory('${tmp.path}/$path')..createSync(recursive: true);
    for (final name in packages) {
      File('${dir.path}/$name/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync("name: '$name'\n");
    }
    return dir;
  }

  test('the same folder named twice, or two ways, is one checkout', () {
    final packages = folder('ws/packages', ['just_dart', 'just_tiled']);
    final twice = DevLinks.scanAll([
      packages,
      Directory('${tmp.path}/ws/other/../packages'),
      if (Platform.isWindows)
        Directory(packages.path.toUpperCase().replaceAll('/', r'\')),
    ]);
    expect(twice.map((c) => c.name), ['just_dart', 'just_tiled']);
    expect(twice.first.path, isNot(contains('..')));
  });

  test('a package checked out in two folders is a clash', () {
    final a = folder('a', ['just_dart']);
    final b = folder('b', ['just_dart']);
    expect(() => DevLinks.scanAll([a, b]), throwsA(isA<DevLinkClash>()));
  });
}

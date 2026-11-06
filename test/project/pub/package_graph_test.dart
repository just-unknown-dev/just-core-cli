// What pub resolved: who depends on whom, and what ships with the app.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:just_core_cli/project.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('just_graph_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  PackageGraph graph() {
    File('${tmp.path}/.dart_tool/package_graph.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode({
          'roots': ['game'],
          'packages': [
            {
              'name': 'game',
              'version': '1.0.0',
              'dependencies': ['just_game_engine'],
              'devDependencies': ['just_core_cli', 'test'],
            },
            {
              'name': 'just_game_engine',
              'version': '2.0.0-dev.4',
              'dependencies': ['just_physics_engine'],
            },
            {'name': 'just_physics_engine', 'version': '2.0.0'},
            {
              'name': 'just_core_cli',
              'version': '0.2.0',
              'dependencies': ['args'],
            },
            {'name': 'args', 'version': 'not a version'},
            {'name': 'test', 'version': '1.25.6'},
          ],
        }),
      );
    return PackageGraph.read(tmp.path)!;
  }

  test('what ships with the app: dependencies of a root, through others; '
      'never a dev dependency', () {
    final g = graph();
    expect(g.shipsWithApp('just_game_engine'), isTrue);
    expect(g.shipsWithApp('just_physics_engine'), isTrue);
    expect(g.shipsWithApp('just_core_cli'), isFalse);
    expect(g.shipsWithApp('args'), isFalse);
    expect(g.shipsWithApp('nothing'), isFalse);
  });

  test('who depends on a package directly, dev dependencies of a root too', () {
    final g = graph();
    expect(g.dependentsOf('just_physics_engine'), {'just_game_engine'});
    expect(g.dependentsOf('just_core_cli'), {'game'});
    expect(g.dependentsOf('game'), isEmpty);
  });

  test('versions as pub resolved them; one that is no version is null', () {
    final g = graph();
    expect(g.versionOf('just_game_engine'), Version.parse('2.0.0-dev.4'));
    expect(g.versionOf('args'), isNull);
    expect(g.versionOf('nothing'), isNull);
    expect(PackageGraph.read('${tmp.path}/none'), isNull);
  });
}

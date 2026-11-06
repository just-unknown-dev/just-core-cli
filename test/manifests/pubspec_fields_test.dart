// A pubspec's own name and version, read from its text.

import 'package:just_core_cli/just_core_cli.dart';
import 'package:test/test.dart';

void main() {
  test('reads the top-level name and version, quotes and comments off', () {
    const text =
        'name: just_tool # the tool\n'
        "version: '1.2.3-dev.1'\n"
        'dependencies:\n'
        '  version: 9.9.9\n';
    expect(PubspecFields.name(text), 'just_tool');
    expect(PubspecFields.version(text), '1.2.3-dev.1');
    expect(PubspecFields.version('version: "2.0.0"\r\n'), '2.0.0');
  });

  test('a field that is not there, or only nested, is null', () {
    expect(PubspecFields.version('name: x\n'), isNull);
    expect(PubspecFields.name('environment:\n  name: x\n'), isNull);
    expect(PubspecFields.version("version: ''\n"), isNull);
  });
}

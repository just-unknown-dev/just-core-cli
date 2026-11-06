// The tool sets this version of just_core_cli carries.

import 'package:just_core_cli/just_core_cli.dart';
import 'package:test/test.dart';

void main() {
  test('the current set pins this very just_core_cli, and comes last', () {
    final core = ToolSet.current['just_core_cli']!;
    expect(core.versions.allows(Version.parse(justCoreCliVersion)), isTrue);
    expect(core.dev, isTrue);
    expect(ToolSet.known.last, same(ToolSet.current));
    expect(ToolSet.current.kinds['game'], 'just_game_engine_cli');
    expect(ToolSet.current['just_game_engine_cli'], isNotNull);
  });

  test("an older set stays known, so a project on it can be moved on", () {
    expect(ToolSet.named('2026.10'), isNotNull);
    expect(ToolSet.named('2026.10')!['just_core_cli']!.constraint, '^0.1.0');
    expect(ToolSet.named(ToolSet.current.id), same(ToolSet.current));
    expect(ToolSet.named('1999.01'), isNull);
    expect(
      ToolSet.known.map((s) => s.id).toSet(),
      hasLength(ToolSet.known.length),
      reason: 'one id each',
    );
  });
}

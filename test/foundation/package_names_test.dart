// The names Windows reserves for devices: one list for package ids and for
// the paths in an archive.

import 'package:just_core_cli/just_core_cli.dart';
import 'package:test/test.dart';

void main() {
  test('every device name is one, in any case, 0 and the superscripts too', () {
    for (final name in [
      'con', 'PRN', 'Aux', 'nul', 'com0', 'COM1', 'com9', 'lpt0', 'LPT5', //
      'COM¹', 'com²', 'LPT³',
    ]) {
      expect(PackageNames.isWindowsDevice(name), isTrue, reason: name);
    }
    for (final name in ['console', 'com10', 'lpt', 'nul_', 'com⁴']) {
      expect(PackageNames.isWindowsDevice(name), isFalse, reason: name);
    }
    expect(PackageNames.idProblem('com0'), contains('device name'));
  });

  test('an archive path naming a device is refused, extension or not', () {
    for (final path in [
      'com0/x.txt',
      'assets/LPT0.png',
      'aux.json',
      'docs/COM¹',
    ]) {
      expect(SafePaths.isSafe(path), isFalse, reason: path);
    }
    expect(SafePaths.isSafe('assets/com10.png'), isTrue);
  });
}

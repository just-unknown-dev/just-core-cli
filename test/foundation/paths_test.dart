// Paths as text: normalised, dots resolved, and made absolute from a folder
// as Windows or a POSIX system reads them.

import 'package:just_core_cli/just_core_cli.dart';
import 'package:test/test.dart';

void main() {
  test('normalPath keeps a drive root, and drops any other trailing /', () {
    expect(normalPath(r'C:\games\'), 'C:/games');
    expect(normalPath('C:/'), 'C:/');
    expect(normalPath('/'), '/');
  });

  test('resolveDots never climbs above a drive, a share or /', () {
    expect(resolveDots('C:/app/./lib/../assets'), 'C:/app/assets');
    expect(resolveDots('C:/../x'), 'C:/x');
    expect(resolveDots('//server/share/a/../../b'), '//server/share/b');
    expect(resolveDots('a/../../b'), '../b');
    expect(pathRoot('//server/share/x'), '//server/share/');
  });

  group('resolvePath on Windows', () {
    String on(String base, String path) =>
        resolvePath(base, path, windows: true);

    test('a relative folder is in the working folder', () {
      expect(on('D:/work', r'games\space_rocks'), 'D:/work/games/space_rocks');
      expect(on('D:/work', '../games'), 'D:/games');
    });

    test('a folder from the root of the drive is not joined to the working '
        'folder', () {
      expect(on('D:/work', r'\games\space_rocks'), 'D:/games/space_rocks');
      expect(on('D:/work', '/games/space_rocks'), 'D:/games/space_rocks');
      expect(on('//server/share/work', r'\games'), '//server/share/games');
    });

    test('a folder on a drive without its root is in that drive', () {
      expect(on('C:/work', 'C:games'), 'C:/work/games');
      expect(on('c:/work', 'C:games'), 'c:/work/games');
      expect(on('D:/work', 'C:games'), 'C:/games');
    });

    test('an absolute path or a share is kept', () {
      expect(on('D:/work', r'C:\games'), 'C:/games');
      expect(on('D:/work', r'\\server\share\x'), '//server/share/x');
    });
  });

  test('resolvePath elsewhere: / starts at the root, the rest is relative', () {
    String on(String base, String path) =>
        resolvePath(base, path, windows: false);
    expect(on('/home/me', 'games/x'), '/home/me/games/x');
    expect(on('/home/me', '/games/x'), '/games/x');
    expect(on('/home/me', 'C:games'), '/home/me/C:games');
  });
}

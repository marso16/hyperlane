import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/file_names.dart';
import 'package:path/path.dart' as p;

void main() {
  test('path traversal and absolute paths are neutralized', () {
    expect(sanitizeRelativePath('../../etc/passwd'), ['etc', 'passwd']);
    expect(sanitizeRelativePath(r'..\..\Windows\System32\x.dll'),
        ['Windows', 'System32', 'x.dll']);
    expect(sanitizeRelativePath('/abs/file.txt'), ['abs', 'file.txt']);
    expect(sanitizeRelativePath(r'C:\Users\me\a.txt'), ['C_', 'Users', 'me', 'a.txt']);
    expect(sanitizeRelativePath(''), ['file']);
    expect(sanitizeRelativePath('../..'), ['file']);
  });

  test('Windows-hostile names are made safe', () {
    expect(sanitizeComponent('what?.txt'), 'what_.txt');
    expect(sanitizeComponent('CON'), '_CON');
    expect(sanitizeComponent('nul.txt'), '_nul.txt');
    expect(sanitizeComponent('trailing. . '), 'trailing');
    expect(sanitizeComponent('tab\there'), 'tab_here');
    expect(sanitizeComponent('${'a' * 300}.jpg').length, 200);
    expect(sanitizeComponent('${'a' * 300}.jpg'), endsWith('.jpg'));
  });

  test('uniquePath adds (1), (2) for existing and reserved names', () async {
    final dir = await Directory.systemTemp.createTemp('hl_names');
    addTearDown(() => dir.delete(recursive: true));
    await File(p.join(dir.path, 'a.txt')).create();

    final taken = <String>{};
    expect(p.basename(uniquePath(dir.path, ['a.txt'], taken: taken)), 'a (1).txt');
    expect(p.basename(uniquePath(dir.path, ['a.txt'], taken: taken)), 'a (2).txt');
    expect(p.basename(uniquePath(dir.path, ['b'], taken: taken)), 'b');
    expect(p.basename(uniquePath(dir.path, ['B'], taken: taken)), 'B (1)');
  });

  test('isInside', () {
    expect(isInside('/save', '/save/a/b.txt'), isTrue);
    expect(isInside('/save', '/save/../etc/x'), isFalse);
    expect(isInside('/save', '/saved/x'), isFalse);
  });
}

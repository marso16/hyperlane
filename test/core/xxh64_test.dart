import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/xxh64.dart';

/// Unsigned 64-bit hex. Dart ints are signed, so print each half separately.
String hex(int v) =>
    (v >>> 32).toRadixString(16).padLeft(8, '0') +
    (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');

void main() {
  // Reference values from the official xxhash library (python xxhash 3.x).
  final data = Uint8List.fromList(
    List.generate(1000, (i) => (i * 31 + 7) & 255),
  );
  const expected = {
    0: 'ef46db3751d8e999',
    1: 'a96c7f0ce858bbb7',
    3: '56e6957632a487f9',
    4: 'c60d15b1e3ff8f04',
    7: 'afbefc3d6c6f9a8e',
    8: '3da5c7aa269683e0',
    15: 'ae2a37eb9357caa7',
    16: 'a19ad429b02bc413',
    31: '4a74f3a1a39ad4a1',
    32: '8d57d6a4671cc43d',
    33: '62c9fd21ed857664',
    63: '5c320a0d2707057f',
    64: '7bbabbc45729d17e',
    100: 'efa0ad2d3e70c151',
    1000: '99594f4828043d35',
  };

  test('matches reference vectors for every code path', () {
    expected.forEach((len, want) {
      expect(hex(Xxh64.hash(data, 0, len)), want, reason: 'length $len');
    });
    expect(hex(Xxh64.hash(Uint8List.fromList(utf8.encode('abc')))),
        '44bc2cf5ad770999');
  });

  test('offset and length select a sub-range', () {
    final padded = Uint8List(1010)..setRange(5, 1005, data);
    expect(hex(Xxh64.hash(padded, 5, 1000)), expected[1000]);
  });
}

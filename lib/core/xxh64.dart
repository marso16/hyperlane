import 'dart:typed_data';

/// xxHash64 (seed 0): a very fast non-cryptographic checksum.
///
/// Used to catch corrupted chunks on the wire. It is not a security measure:
/// anyone on the network could forge it. Dart's native `int` is 64-bit and
/// wraps on overflow, which is exactly the arithmetic xxHash64 needs.
abstract final class Xxh64 {
  static const _p1 = 0x9E3779B185EBCA87;
  static const _p2 = 0xC2B2AE3D27D4EB4F;
  static const _p3 = 0x165667B19E3779F9;
  static const _p4 = 0x85EBCA77C2B2AE63;
  static const _p5 = 0x27D4EB2F165667C5;

  static int _rotl(int x, int r) => (x << r) | (x >>> (64 - r));

  static int _round(int acc, int input) {
    acc += input * _p2;
    acc = _rotl(acc, 31);
    return acc * _p1;
  }

  static int _merge(int acc, int val) {
    acc ^= _round(0, val);
    return acc * _p1 + _p4;
  }

  /// Hashes [length] bytes of [data] starting at [offset].
  static int hash(Uint8List data, [int offset = 0, int? length]) {
    final len = length ?? data.length - offset;
    final bd = ByteData.sublistView(data, offset, offset + len);
    var i = 0;
    int h;

    if (len >= 32) {
      var v1 = _p1 + _p2;
      var v2 = _p2;
      var v3 = 0;
      var v4 = -_p1;
      final limit = len - 32;
      while (i <= limit) {
        v1 = _round(v1, bd.getUint64(i, Endian.little));
        v2 = _round(v2, bd.getUint64(i + 8, Endian.little));
        v3 = _round(v3, bd.getUint64(i + 16, Endian.little));
        v4 = _round(v4, bd.getUint64(i + 24, Endian.little));
        i += 32;
      }
      h = _rotl(v1, 1) + _rotl(v2, 7) + _rotl(v3, 12) + _rotl(v4, 18);
      h = _merge(h, v1);
      h = _merge(h, v2);
      h = _merge(h, v3);
      h = _merge(h, v4);
    } else {
      h = _p5;
    }

    h += len;

    while (i + 8 <= len) {
      h ^= _round(0, bd.getUint64(i, Endian.little));
      h = _rotl(h, 27) * _p1 + _p4;
      i += 8;
    }
    if (i + 4 <= len) {
      h ^= bd.getUint32(i, Endian.little) * _p1;
      h = _rotl(h, 23) * _p2 + _p3;
      i += 4;
    }
    while (i < len) {
      h ^= bd.getUint8(i) * _p5;
      h = _rotl(h, 11) * _p1;
      i++;
    }

    h ^= h >>> 33;
    h *= _p2;
    h ^= h >>> 29;
    h *= _p3;
    h ^= h >>> 32;
    return h;
  }
}

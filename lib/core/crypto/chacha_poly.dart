import 'dart:typed_data';

/// ChaCha20-Poly1305 authenticated encryption (RFC 8439), in pure Dart.
///
/// Written for speed on the transfer path: whole 64-byte ChaCha blocks are
/// XORed as 32-bit words straight in the caller's buffer, and Poly1305 runs on
/// 26-bit limbs, which fit Dart's 64-bit integers without overflow. Native
/// platforms only (the web's 53-bit numbers would break both).
///
/// Checked against RFC 8439's test vectors and against OpenSSL (through
/// Python's `cryptography`) in `test/core/chacha_poly_test.dart`.
class ChaChaPoly {
  ChaChaPoly(Uint8List key) : _key = _words(key, 32) {
    if (key.length != 32) throw ArgumentError('ChaCha20 key must be 32 bytes');
    // Every platform Hyperlane runs on is little-endian; the word views
    // below rely on it.
    if (Endian.host != Endian.little) throw UnsupportedError('big-endian host');
  }

  static const tagLength = 16;
  static const nonceLength = 12;

  final Uint32List _key;
  final _state = Uint32List(16);
  final _block = Uint32List(16);
  late final _blockBytes = Uint8List.view(_block.buffer);
  final _pad = Uint8List(16);

  /// Encrypts `data[start, end)` in place and returns the 16-byte tag over
  /// [aad] and the ciphertext.
  Uint8List seal(Uint8List nonce, Uint8List data, int start, int end, {Uint8List? aad}) {
    _setNonce(nonce);
    final mac = _polyFor();
    _xor(data, start, end, 1);
    return _finishMac(mac, aad, data, start, end);
  }

  /// Checks [tag] and, only when it matches, decrypts `data[start, end)` in
  /// place. Returns false (leaving the data untouched) on a mismatch.
  bool open(Uint8List nonce, Uint8List data, int start, int end, Uint8List tag, {Uint8List? aad}) {
    if (tag.length != tagLength) return false;
    _setNonce(nonce);
    final mac = _polyFor();
    final expected = _finishMac(mac, aad, data, start, end);
    var diff = 0;
    for (var i = 0; i < tagLength; i++) {
      diff |= expected[i] ^ tag[i];
    }
    if (diff != 0) return false;
    _xor(data, start, end, 1);
    return true;
  }

  /// Like [seal], but works through the data in [slice]-sized steps and lets
  /// the isolate's other work (socket reads and writes) run between them, so
  /// sealing a big chunk does not stall the network.
  Future<Uint8List> sealAsync(
    Uint8List nonce,
    Uint8List data,
    int start,
    int end, {
    Uint8List? aad,
    int slice = defaultSlice,
  }) async {
    _setNonce(nonce);
    final mac = _polyFor();
    final a = aad ?? Uint8List(0);
    _feedPadded(mac, a, 0, a.length);
    var at = start;
    var counter = 1;
    while (at < end) {
      final stop = at + slice < end ? at + slice : end;
      _setNonce(nonce); // another call may have run while we waited
      _xor(data, at, stop, counter);
      _feedPadded(mac, data, at, stop); // whole blocks except at the very end
      counter += (stop - at) ~/ 64;
      at = stop;
      if (at < end) await _breathe();
    }
    return _finishLengths(mac, a.length, end - start);
  }

  /// Like [open], in [slice]-sized steps (see [sealAsync]). Checking and
  /// decrypting happen in one pass, so on a mismatch the data is left
  /// scrambled: callers must throw it away, never use it.
  Future<bool> openAsync(
    Uint8List nonce,
    Uint8List data,
    int start,
    int end,
    Uint8List tag, {
    Uint8List? aad,
    int slice = defaultSlice,
  }) async {
    if (tag.length != tagLength) return false;
    _setNonce(nonce);
    final mac = _polyFor();
    final a = aad ?? Uint8List(0);
    _feedPadded(mac, a, 0, a.length);
    var at = start;
    var counter = 1;
    while (at < end) {
      final stop = at + slice < end ? at + slice : end;
      _feedPadded(mac, data, at, stop);
      _setNonce(nonce);
      _xor(data, at, stop, counter);
      counter += (stop - at) ~/ 64;
      at = stop;
      if (at < end) await _breathe();
    }
    final expected = _finishLengths(mac, a.length, end - start);
    var diff = 0;
    for (var i = 0; i < tagLength; i++) {
      diff |= expected[i] ^ tag[i];
    }
    return diff == 0;
  }

  /// A multiple of 64, so every slice but the last is whole ChaCha blocks.
  static const defaultSlice = 256 * 1024;

  static Future<void> _breathe() => Future<void>.delayed(Duration.zero);

  /// Plain ChaCha20 keystream XOR from block [counter] (for tests).
  void xorStream(Uint8List nonce, int counter, Uint8List data) {
    _setNonce(nonce);
    _xor(data, 0, data.length, counter);
  }

  // ----------------------------------------------------------------- ChaCha

  void _setNonce(Uint8List nonce) {
    if (nonce.length != nonceLength) throw ArgumentError('nonce must be 12 bytes');
    final n = ByteData.sublistView(nonce);
    final st = _state;
    st[0] = 0x61707865;
    st[1] = 0x3320646e;
    st[2] = 0x79622d32;
    st[3] = 0x6b206574;
    for (var i = 0; i < 8; i++) {
      st[4 + i] = _key[i];
    }
    st[13] = n.getUint32(0, Endian.little);
    st[14] = n.getUint32(4, Endian.little);
    st[15] = n.getUint32(8, Endian.little);
  }

  /// One block of keystream for [counter] into [_block].
  void _keystream(int counter) {
    final st = _state;
    st[12] = counter & 0xffffffff;
    var x0 = st[0], x1 = st[1], x2 = st[2], x3 = st[3];
    var x4 = st[4], x5 = st[5], x6 = st[6], x7 = st[7];
    var x8 = st[8], x9 = st[9], x10 = st[10], x11 = st[11];
    var x12 = st[12], x13 = st[13], x14 = st[14], x15 = st[15];
    for (var r = 0; r < 10; r++) {
      // Columns.
      x0 = (x0 + x4) & 0xffffffff; x12 ^= x0; x12 = ((x12 << 16) | (x12 >> 16)) & 0xffffffff;
      x8 = (x8 + x12) & 0xffffffff; x4 ^= x8; x4 = ((x4 << 12) | (x4 >> 20)) & 0xffffffff;
      x0 = (x0 + x4) & 0xffffffff; x12 ^= x0; x12 = ((x12 << 8) | (x12 >> 24)) & 0xffffffff;
      x8 = (x8 + x12) & 0xffffffff; x4 ^= x8; x4 = ((x4 << 7) | (x4 >> 25)) & 0xffffffff;
      x1 = (x1 + x5) & 0xffffffff; x13 ^= x1; x13 = ((x13 << 16) | (x13 >> 16)) & 0xffffffff;
      x9 = (x9 + x13) & 0xffffffff; x5 ^= x9; x5 = ((x5 << 12) | (x5 >> 20)) & 0xffffffff;
      x1 = (x1 + x5) & 0xffffffff; x13 ^= x1; x13 = ((x13 << 8) | (x13 >> 24)) & 0xffffffff;
      x9 = (x9 + x13) & 0xffffffff; x5 ^= x9; x5 = ((x5 << 7) | (x5 >> 25)) & 0xffffffff;
      x2 = (x2 + x6) & 0xffffffff; x14 ^= x2; x14 = ((x14 << 16) | (x14 >> 16)) & 0xffffffff;
      x10 = (x10 + x14) & 0xffffffff; x6 ^= x10; x6 = ((x6 << 12) | (x6 >> 20)) & 0xffffffff;
      x2 = (x2 + x6) & 0xffffffff; x14 ^= x2; x14 = ((x14 << 8) | (x14 >> 24)) & 0xffffffff;
      x10 = (x10 + x14) & 0xffffffff; x6 ^= x10; x6 = ((x6 << 7) | (x6 >> 25)) & 0xffffffff;
      x3 = (x3 + x7) & 0xffffffff; x15 ^= x3; x15 = ((x15 << 16) | (x15 >> 16)) & 0xffffffff;
      x11 = (x11 + x15) & 0xffffffff; x7 ^= x11; x7 = ((x7 << 12) | (x7 >> 20)) & 0xffffffff;
      x3 = (x3 + x7) & 0xffffffff; x15 ^= x3; x15 = ((x15 << 8) | (x15 >> 24)) & 0xffffffff;
      x11 = (x11 + x15) & 0xffffffff; x7 ^= x11; x7 = ((x7 << 7) | (x7 >> 25)) & 0xffffffff;
      // Diagonals.
      x0 = (x0 + x5) & 0xffffffff; x15 ^= x0; x15 = ((x15 << 16) | (x15 >> 16)) & 0xffffffff;
      x10 = (x10 + x15) & 0xffffffff; x5 ^= x10; x5 = ((x5 << 12) | (x5 >> 20)) & 0xffffffff;
      x0 = (x0 + x5) & 0xffffffff; x15 ^= x0; x15 = ((x15 << 8) | (x15 >> 24)) & 0xffffffff;
      x10 = (x10 + x15) & 0xffffffff; x5 ^= x10; x5 = ((x5 << 7) | (x5 >> 25)) & 0xffffffff;
      x1 = (x1 + x6) & 0xffffffff; x12 ^= x1; x12 = ((x12 << 16) | (x12 >> 16)) & 0xffffffff;
      x11 = (x11 + x12) & 0xffffffff; x6 ^= x11; x6 = ((x6 << 12) | (x6 >> 20)) & 0xffffffff;
      x1 = (x1 + x6) & 0xffffffff; x12 ^= x1; x12 = ((x12 << 8) | (x12 >> 24)) & 0xffffffff;
      x11 = (x11 + x12) & 0xffffffff; x6 ^= x11; x6 = ((x6 << 7) | (x6 >> 25)) & 0xffffffff;
      x2 = (x2 + x7) & 0xffffffff; x13 ^= x2; x13 = ((x13 << 16) | (x13 >> 16)) & 0xffffffff;
      x8 = (x8 + x13) & 0xffffffff; x7 ^= x8; x7 = ((x7 << 12) | (x7 >> 20)) & 0xffffffff;
      x2 = (x2 + x7) & 0xffffffff; x13 ^= x2; x13 = ((x13 << 8) | (x13 >> 24)) & 0xffffffff;
      x8 = (x8 + x13) & 0xffffffff; x7 ^= x8; x7 = ((x7 << 7) | (x7 >> 25)) & 0xffffffff;
      x3 = (x3 + x4) & 0xffffffff; x14 ^= x3; x14 = ((x14 << 16) | (x14 >> 16)) & 0xffffffff;
      x9 = (x9 + x14) & 0xffffffff; x4 ^= x9; x4 = ((x4 << 12) | (x4 >> 20)) & 0xffffffff;
      x3 = (x3 + x4) & 0xffffffff; x14 ^= x3; x14 = ((x14 << 8) | (x14 >> 24)) & 0xffffffff;
      x9 = (x9 + x14) & 0xffffffff; x4 ^= x9; x4 = ((x4 << 7) | (x4 >> 25)) & 0xffffffff;
    }
    final b = _block;
    b[0] = x0 + st[0];
    b[1] = x1 + st[1];
    b[2] = x2 + st[2];
    b[3] = x3 + st[3];
    b[4] = x4 + st[4];
    b[5] = x5 + st[5];
    b[6] = x6 + st[6];
    b[7] = x7 + st[7];
    b[8] = x8 + st[8];
    b[9] = x9 + st[9];
    b[10] = x10 + st[10];
    b[11] = x11 + st[11];
    b[12] = x12 + st[12];
    b[13] = x13 + st[13];
    b[14] = x14 + st[14];
    b[15] = x15 + st[15];
  }

  /// XORs keystream from block [counter] over `data[start, end)`.
  void _xor(Uint8List data, int start, int end, int counter) {
    final len = end - start;
    final whole = len ~/ 64;
    final abs = data.offsetInBytes + start;
    var done = 0;
    if (abs % 4 == 0 && whole > 0) {
      // Fast path: 16 words at a time, in place.
      final words = data.buffer.asUint32List(abs, whole * 16);
      final b = _block;
      for (var i = 0; i < whole; i++) {
        _keystream(counter + i);
        final o = i * 16;
        for (var w = 0; w < 16; w++) {
          words[o + w] ^= b[w];
        }
      }
      done = whole * 64;
      counter += whole;
    }
    final ks = _blockBytes;
    while (done < len) {
      _keystream(counter++);
      final n = len - done < 64 ? len - done : 64;
      final at = start + done;
      for (var i = 0; i < n; i++) {
        data[at + i] ^= ks[i];
      }
      done += n;
    }
  }

  // --------------------------------------------------------------- Poly1305

  _Poly1305 _polyFor() {
    _keystream(0);
    return _Poly1305(Uint8List.fromList(_blockBytes.sublist(0, 32)));
  }

  Uint8List _finishMac(_Poly1305 mac, Uint8List? aad, Uint8List data, int start, int end) {
    final a = aad ?? Uint8List(0);
    _feedPadded(mac, a, 0, a.length);
    _feedPadded(mac, data, start, end);
    return _finishLengths(mac, a.length, end - start);
  }

  Uint8List _finishLengths(_Poly1305 mac, int aadLength, int dataLength) {
    final lens = ByteData(16)
      ..setUint64(0, aadLength, Endian.little)
      ..setUint64(8, dataLength, Endian.little);
    mac.blocks(lens, 0, 1);
    return mac.finish();
  }

  /// Feeds `bytes[start, end)` padded with zeros to a 16-byte boundary.
  void _feedPadded(_Poly1305 mac, Uint8List bytes, int start, int end) {
    final whole = (end - start) ~/ 16;
    if (whole > 0) mac.blocks(ByteData.sublistView(bytes, start, start + whole * 16), 0, whole);
    final rest = end - start - whole * 16;
    if (rest > 0) {
      _pad.fillRange(0, 16, 0);
      _pad.setRange(0, rest, bytes, start + whole * 16);
      mac.blocks(ByteData.sublistView(_pad), 0, 1);
    }
  }

  static Uint32List _words(Uint8List bytes, int length) {
    final bd = ByteData.sublistView(bytes);
    return Uint32List.fromList([
      for (var i = 0; i < length ~/ 4; i++) bd.getUint32(i * 4, Endian.little),
    ]);
  }
}

/// Poly1305 over whole 16-byte blocks, poly1305-donna-32 style.
class _Poly1305 {
  _Poly1305(Uint8List key) {
    final kd = ByteData.sublistView(key);
    final t0 = kd.getUint32(0, Endian.little);
    final t1 = kd.getUint32(4, Endian.little);
    final t2 = kd.getUint32(8, Endian.little);
    final t3 = kd.getUint32(12, Endian.little);
    _r0 = t0 & 0x3ffffff;
    _r1 = ((t0 >> 26) | (t1 << 6)) & 0x3ffff03;
    _r2 = ((t1 >> 20) | (t2 << 12)) & 0x3ffc0ff;
    _r3 = ((t2 >> 14) | (t3 << 18)) & 0x3f03fff;
    _r4 = (t3 >> 8) & 0x00fffff;
    for (var i = 0; i < 4; i++) {
      _pad[i] = kd.getUint32(16 + i * 4, Endian.little);
    }
  }

  late final int _r0, _r1, _r2, _r3, _r4;
  final _pad = List<int>.filled(4, 0);
  int _h0 = 0, _h1 = 0, _h2 = 0, _h3 = 0, _h4 = 0;

  /// Absorbs [count] full blocks starting at byte [offset] of [m].
  void blocks(ByteData m, int offset, int count) {
    final r0 = _r0, r1 = _r1, r2 = _r2, r3 = _r3, r4 = _r4;
    final s1 = r1 * 5, s2 = r2 * 5, s3 = r3 * 5, s4 = r4 * 5;
    var h0 = _h0, h1 = _h1, h2 = _h2, h3 = _h3, h4 = _h4;
    for (var b = 0; b < count; b++) {
      final o = offset + b * 16;
      final m0 = m.getUint32(o, Endian.little);
      final m1 = m.getUint32(o + 4, Endian.little);
      final m2 = m.getUint32(o + 8, Endian.little);
      final m3 = m.getUint32(o + 12, Endian.little);
      h0 += m0 & 0x3ffffff;
      h1 += ((m0 >> 26) | (m1 << 6)) & 0x3ffffff;
      h2 += ((m1 >> 20) | (m2 << 12)) & 0x3ffffff;
      h3 += ((m2 >> 14) | (m3 << 18)) & 0x3ffffff;
      h4 += (m3 >> 8) | (1 << 24);

      final d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1;
      var d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2;
      var d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3;
      var d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4;
      var d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0;

      var c = d0 >> 26;
      h0 = d0 & 0x3ffffff;
      d1 += c;
      c = d1 >> 26;
      h1 = d1 & 0x3ffffff;
      d2 += c;
      c = d2 >> 26;
      h2 = d2 & 0x3ffffff;
      d3 += c;
      c = d3 >> 26;
      h3 = d3 & 0x3ffffff;
      d4 += c;
      c = d4 >> 26;
      h4 = d4 & 0x3ffffff;
      h0 += c * 5;
      c = h0 >> 26;
      h0 &= 0x3ffffff;
      h1 += c;
    }
    _h0 = h0;
    _h1 = h1;
    _h2 = h2;
    _h3 = h3;
    _h4 = h4;
  }

  Uint8List finish() {
    var h0 = _h0, h1 = _h1, h2 = _h2, h3 = _h3, h4 = _h4;
    var c = h1 >> 26;
    h1 &= 0x3ffffff;
    h2 += c;
    c = h2 >> 26;
    h2 &= 0x3ffffff;
    h3 += c;
    c = h3 >> 26;
    h3 &= 0x3ffffff;
    h4 += c;
    c = h4 >> 26;
    h4 &= 0x3ffffff;
    h0 += c * 5;
    c = h0 >> 26;
    h0 &= 0x3ffffff;
    h1 += c;

    // h - p, used when h >= p = 2^130 - 5.
    var g0 = h0 + 5;
    c = g0 >> 26;
    g0 &= 0x3ffffff;
    var g1 = h1 + c;
    c = g1 >> 26;
    g1 &= 0x3ffffff;
    var g2 = h2 + c;
    c = g2 >> 26;
    g2 &= 0x3ffffff;
    var g3 = h3 + c;
    c = g3 >> 26;
    g3 &= 0x3ffffff;
    final g4 = h4 + c - (1 << 26);
    if (g4 >= 0) {
      h0 = g0;
      h1 = g1;
      h2 = g2;
      h3 = g3;
      h4 = g4;
    }

    final w0 = (h0 | (h1 << 26)) & 0xffffffff;
    final w1 = ((h1 >> 6) | (h2 << 20)) & 0xffffffff;
    final w2 = ((h2 >> 12) | (h3 << 14)) & 0xffffffff;
    final w3 = ((h3 >> 18) | (h4 << 8)) & 0xffffffff;

    final out = ByteData(16);
    var f = w0 + _pad[0];
    out.setUint32(0, f & 0xffffffff, Endian.little);
    f = w1 + _pad[1] + (f >> 32);
    out.setUint32(4, f & 0xffffffff, Endian.little);
    f = w2 + _pad[2] + (f >> 32);
    out.setUint32(8, f & 0xffffffff, Endian.little);
    f = w3 + _pad[3] + (f >> 32);
    out.setUint32(12, f & 0xffffffff, Endian.little);
    return out.buffer.asUint8List();
  }
}

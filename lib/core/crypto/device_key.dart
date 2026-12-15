import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:pointycastle/export.dart';

/// This device's long-term key: a P-256 key pair and a self-signed X.509
/// certificate for TLS.
///
/// The device id is derived from the public key ([idOf]), so anyone who
/// talks to a device over TLS can check that the id it claims is its own.
///
/// Holds only bytes, so it can cross into the engine isolate as it is.
class DeviceKey {
  DeviceKey._(this._d, this.publicPoint, this.certDer);

  final Uint8List _d;

  /// Uncompressed EC point: 0x04, X, Y (65 bytes).
  final Uint8List publicPoint;

  /// The self-signed certificate (DER).
  final Uint8List certDer;

  String get id => idOf(publicPoint);

  static final _domain = ECDomainParameters('prime256v1');

  /// Makes a new key and certificate. Takes about 0.2 s on a phone.
  factory DeviceKey.generate() {
    final gen = ECKeyGenerator()
      ..init(ParametersWithRandom(ECKeyGeneratorParameters(_domain), _random()));
    final pair = gen.generateKeyPair();
    final d = pair.privateKey.d!;
    final point = pair.publicKey.Q!.getEncoded(false);
    final dBytes = _fixed(d, 32);
    return DeviceKey._(dBytes, point, _selfSign(dBytes, point));
  }

  /// Restores a key saved with [toJson]. Returns null if it is damaged.
  static DeviceKey? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final d = base64.decode(json['d'] as String);
      final cert = base64.decode(json['cert'] as String);
      if (d.length != 32) return null;
      final point = _domain.G * _big(d);
      final encoded = point!.getEncoded(false);
      final certPoint = pointOfCert(cert);
      if (certPoint == null || !_same(certPoint, encoded)) return null;
      return DeviceKey._(Uint8List.fromList(d), encoded, Uint8List.fromList(cert));
    } catch (_) {
      return null;
    }
  }

  Map<String, String> toJson() => {'d': base64.encode(_d), 'cert': base64.encode(certDer)};

  /// For `SecurityContext.useCertificateChainBytes`.
  List<int> get certPem => utf8.encode(_pem('CERTIFICATE', certDer));

  /// For `SecurityContext.usePrivateKeyBytes` (SEC 1 "EC PRIVATE KEY").
  List<int> get keyPem {
    final ec = _seq([
      _int(BigInt.one),
      _der(0x04, _d),
      _der(0xa0, _oid(_p256)),
      _der(0xa1, _bits(publicPoint)),
    ]);
    return utf8.encode(_pem('EC PRIVATE KEY', ec));
  }

  /// ECDSA P-256 over SHA-256 of [message], as 64 bytes (r then s).
  Uint8List sign(List<int> message) {
    final signer = Signer('SHA-256/DET-ECDSA')
      ..init(true, PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(_big(_d), _domain)));
    final sig = signer.generateSignature(Uint8List.fromList(message)) as ECSignature;
    return Uint8List.fromList([..._fixed(sig.r, 32), ..._fixed(sig.s, 32)]);
  }

  /// Checks a [sign] signature made by the key whose point is [publicPoint].
  static bool verify(Uint8List publicPoint, List<int> message, Uint8List signature) {
    if (signature.length != 64 || publicPoint.length != 65 || publicPoint[0] != 4) return false;
    try {
      final q = _domain.curve.decodePoint(publicPoint);
      final verifier = Signer('SHA-256/ECDSA')
        ..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(q, _domain)));
      return verifier.verifySignature(
        Uint8List.fromList(message),
        ECSignature(_big(signature.sublist(0, 32)), _big(signature.sublist(32))),
      );
    } catch (_) {
      return false;
    }
  }

  /// The device id of the key with [publicPoint]: the first 32 hex digits of
  /// its SHA-256.
  static String idOf(List<int> publicPoint) => hash.sha256.convert(publicPoint).toString().substring(0, 32);

  /// The public key in a P-256 certificate, or null if [der] is not one.
  static Uint8List? pointOfCert(List<int> der) {
    try {
      final cert = _Der(der).read(0x30).body;
      final tbs = _Der(cert).read(0x30).body;
      final r = _Der(tbs);
      if (r.peek == 0xa0) r.read(0xa0); // version
      r.read(0x02); // serial
      r.read(0x30); // signature algorithm
      r.read(0x30); // issuer
      r.read(0x30); // validity
      r.read(0x30); // subject
      final spki = _Der(r.read(0x30).body);
      final alg = _Der(spki.read(0x30).body);
      if (!_same(alg.read(0x06).body, _oidBody(_ecPublicKey))) return null;
      if (!_same(alg.read(0x06).body, _oidBody(_p256))) return null;
      final bits = spki.read(0x03).body;
      if (bits.length != 66 || bits[0] != 0 || bits[1] != 4) return null;
      return Uint8List.fromList(bits.sublist(1));
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ internals

  static const _ecPublicKey = [1, 2, 840, 10045, 2, 1];
  static const _p256 = [1, 2, 840, 10045, 3, 1, 7];
  static const _ecdsaSha256 = [1, 2, 840, 10045, 4, 3, 2];
  static const _commonName = [2, 5, 4, 3];

  static Uint8List _selfSign(Uint8List d, Uint8List point) {
    final alg = _seq([_oid(_ecdsaSha256)]);
    final name = _seq([
      _der(0x31, _seq([_oid(_commonName), _der(0x0c, utf8.encode('Hyperlane device'))])),
    ]);
    final serial = Uint8List.fromList(List.generate(16, (_) => _secure.nextInt(256)))..[0] &= 0x7f;
    final tbs = _seq([
      _der(0xa0, _int(BigInt.two)), // v3
      _der(0x02, serial[0] == 0 ? (serial..[0] = 1) : serial),
      alg,
      name,
      // Peers pin the key, not the dates; a wide window avoids clock trouble.
      _seq([_der(0x17, ascii.encode('000101000000Z')), _der(0x18, ascii.encode('99991231235959Z'))]),
      name,
      _seq([_seq([_oid(_ecPublicKey), _oid(_p256)]), _der(0x03, [0, ...point])]),
    ]);
    final signer = Signer('SHA-256/DET-ECDSA')
      ..init(true, PrivateKeyParameter<ECPrivateKey>(ECPrivateKey(_big(d), _domain)));
    final sig = signer.generateSignature(tbs) as ECSignature;
    return _seq([tbs, alg, _bits(_seq([_int(sig.r), _int(sig.s)]))]);
  }

  static final _secure = math.Random.secure();

  static SecureRandom _random() {
    final r = FortunaRandom();
    r.seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => _secure.nextInt(256)))));
    return r;
  }

  static BigInt _big(List<int> bytes) {
    var v = BigInt.zero;
    for (final b in bytes) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }

  static Uint8List _fixed(BigInt v, int length) {
    final out = Uint8List(length);
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    return out;
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static String _pem(String label, List<int> body) {
    final b = base64.encode(body);
    final lines = [for (var i = 0; i < b.length; i += 64) b.substring(i, math.min(i + 64, b.length))];
    return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
  }

  // DER writing: just what a small certificate needs.

  static Uint8List _der(int tag, List<int> body) {
    final b = BytesBuilder()..addByte(tag);
    final n = body.length;
    if (n < 128) {
      b.addByte(n);
    } else {
      final len = <int>[];
      for (var x = n; x > 0; x >>= 8) {
        len.insert(0, x & 0xff);
      }
      b
        ..addByte(0x80 | len.length)
        ..add(len);
    }
    b.add(body);
    return b.toBytes();
  }

  static Uint8List _seq(List<List<int>> parts) => _der(0x30, [for (final p in parts) ...p]);
  static Uint8List _bits(List<int> bytes) => _der(0x03, [0, ...bytes]);

  static Uint8List _int(BigInt v) {
    var bytes = v == BigInt.zero ? <int>[0] : _fixed(v, (v.bitLength + 7) ~/ 8).toList();
    if (bytes[0] & 0x80 != 0) bytes = [0, ...bytes];
    return _der(0x02, bytes);
  }

  static List<int> _oidBody(List<int> parts) {
    final out = <int>[parts[0] * 40 + parts[1]];
    for (final p in parts.skip(2)) {
      final chunk = <int>[p & 0x7f];
      for (var v = p >> 7; v > 0; v >>= 7) {
        chunk.insert(0, 0x80 | (v & 0x7f));
      }
      out.addAll(chunk);
    }
    return out;
  }

  static Uint8List _oid(List<int> parts) => _der(0x06, _oidBody(parts));
}

/// Reads DER elements one after another.
class _Der {
  _Der(this._bytes);
  final List<int> _bytes;
  int _at = 0;

  int get peek => _bytes[_at];

  ({int tag, List<int> body}) read(int expectTag) {
    final tag = _bytes[_at++];
    if (tag != expectTag) throw const FormatException('unexpected DER tag');
    var len = _bytes[_at++];
    if (len & 0x80 != 0) {
      final n = len & 0x7f;
      if (n == 0 || n > 3) throw const FormatException('bad DER length');
      len = 0;
      for (var i = 0; i < n; i++) {
        len = (len << 8) | _bytes[_at++];
      }
    }
    if (_at + len > _bytes.length) throw const FormatException('DER runs past the end');
    final body = _bytes.sublist(_at, _at + len);
    _at += len;
    return (tag: tag, body: body);
  }
}

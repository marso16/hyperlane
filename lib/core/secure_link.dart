import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'byte_reader.dart';
import 'crypto/chacha_poly.dart';
import 'crypto/device_key.dart';
import 'errors.dart';
import 'protocol.dart';

/// The other device runs Hyperlane 1.0, which has no encryption.
class PeerOutdated extends TransferFailed {
  const PeerOutdated([String? name])
      : super('${name ?? 'That device'} runs an older Hyperlane without encryption. '
            'Update it to 1.1 or later, then try again.');
}

/// The device at the address is not the one expected: its key does not
/// match the id it was paired or listed with.
class PeerMismatch extends TransferFailed {
  const PeerMismatch([String? name])
      : super('The device answering is not ${name ?? 'the one you picked'}: its key does not match. '
            'Someone may be pretending to be it, or it was reinstalled. '
            'If it was reinstalled, unpair it in Settings and pair again.');
}

/// The TLS handshake did not finish (the network dropped, say). Unlike
/// [PeerMismatch] and [PeerOutdated], trying again may work.
class HandshakeFailed extends TransferFailed {
  const HandshakeFailed() : super('Could not open a secure connection to that device.');
}

/// A TLS connection to another Hyperlane device whose key has been checked.
class SecureLink {
  SecureLink._(this.socket, this.peerId, this.peerCertDer);

  final SecureSocket socket;

  /// The id derived from the other device's key (see [DeviceKey.idOf]).
  final String peerId;
  final Uint8List peerCertDer;
}

final _clientContext = SecurityContext(withTrustedRoots: false)
  ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3;

/// The TLS context of this device's server.
SecurityContext serverContext(DeviceKey key) => SecurityContext(withTrustedRoots: false)
  ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_3
  ..useCertificateChainBytes(key.certPem)
  ..usePrivateKeyBytes(key.keyPem);

/// Opens a TLS 1.3 connection to the Hyperlane device at [host]:[port].
///
/// With [expectId], refuses any device whose key is not that id's
/// ([PeerMismatch]). A device that only speaks 1.0 gives [PeerOutdated].
/// A [SocketException] means nothing answered at all.
Future<SecureLink> connectSecure(
  InternetAddress host,
  int port, {
  String? expectId,
  String? expectName,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final raw = await Socket.connect(host, port, timeout: timeout);
  // A write to a link that has died fails through `done`, not where it was
  // made. Reads and flushes already report it, so keep it from going
  // unhandled.
  raw.done.ignore();
  String? seen;
  final SecureSocket socket;
  try {
    socket = await SecureSocket.secure(
      raw,
      context: _clientContext,
      onBadCertificate: (cert) {
        final point = DeviceKey.pointOfCert(cert.der);
        if (point == null) return false;
        seen = DeviceKey.idOf(point);
        return expectId == null || seen == expectId;
      },
    ).timeout(timeout);
  } catch (_) {
    raw.destroy();
    if (expectId != null && seen != null && seen != expectId) throw PeerMismatch(expectName);
    if (await _speaksV1(host, port)) throw PeerOutdated(expectName);
    throw const HandshakeFailed();
  }
  socket.done.ignore();
  final der = socket.peerCertificate?.der;
  final point = der == null ? null : DeviceKey.pointOfCert(der);
  final id = point == null ? null : DeviceKey.idOf(point);
  if (id == null || (expectId != null && id != expectId)) {
    socket.destroy();
    throw PeerMismatch(expectName);
  }
  return SecureLink._(socket, id, der!);
}

/// True if a Hyperlane 1.0 device answers a plain ping at [host]:[port].
Future<bool> _speaksV1(InternetAddress host, int port) async {
  Socket? s;
  ByteReader? r;
  try {
    s = await Socket.connect(host, port, timeout: const Duration(seconds: 3));
    r = ByteReader(s, highWater: 64 * 1024);
    s.add(encodeJsonFrame({
      't': 'ping',
      'v': 1,
      'from': const PeerInfo(id: '', name: 'Hyperlane', os: 'DEV').toJson(),
    }));
    await s.flush();
    final reply = await readJsonFrame(r).timeout(const Duration(seconds: 3));
    return reply['t'] == 'pong' && reply['v'] == 1;
  } catch (_) {
    return false;
  } finally {
    s?.destroy();
    await r?.cancel();
  }
}

// ------------------------------------------------------------ sender proof

const _proofLabel = 'hyperlane v2 sender proof';

/// Proves to the device with [peerCertDer] that this message comes from
/// [me]. Only ever sent inside TLS, and bound to that one device.
Map<String, String> proofFor(DeviceKey me, List<int> peerCertDer) {
  final message = [...utf8.encode(_proofLabel), ...sha256.convert(peerCertDer).bytes];
  return {'key': base64.encode(me.publicPoint), 'sig': base64.encode(me.sign(message))};
}

/// The device id proven by [proof] for this device's certificate
/// [myCertDer], or null if the proof is missing or wrong.
String? checkProof(Object? proof, List<int> myCertDer) {
  if (proof is! Map) return null;
  try {
    final point = base64.decode(proof['key'] as String);
    final sig = base64.decode(proof['sig'] as String);
    final message = [...utf8.encode(_proofLabel), ...sha256.convert(myCertDer).bytes];
    return DeviceKey.verify(point, message, sig) ? DeviceKey.idOf(point) : null;
  } catch (_) {
    return null;
  }
}

// ------------------------------------------------------- the first byte

/// A new incoming connection after its first bytes arrived, which say what
/// it is: TLS (`0x16`), a sealed data lane ([FrameType.lane]) or a 1.0
/// frame ([FrameType.json]).
class Peeked {
  Peeked._(this.socket, this._sub, this.head);

  final Socket socket;
  final StreamSubscription<Uint8List> _sub;
  final Uint8List head;

  int get first => head[0];

  static const tlsHandshake = 0x16;

  /// Waits for the first bytes of [socket].
  static Future<Peeked> of(Socket socket, {Duration timeout = const Duration(seconds: 10)}) async {
    final got = Completer<Uint8List>();
    late final StreamSubscription<Uint8List> sub;
    sub = socket.listen(
      (data) {
        if (data.isEmpty || got.isCompleted) return;
        sub.pause();
        got.complete(data);
      },
      onError: (Object e, StackTrace st) {
        if (!got.isCompleted) got.completeError(e, st);
      },
      onDone: () {
        if (!got.isCompleted) got.completeError(const ConnectionClosed());
      },
      cancelOnError: true,
    );
    try {
      return Peeked._(socket, sub, await got.future.timeout(timeout));
    } catch (_) {
      await sub.cancel();
      rethrow;
    }
  }

  /// Hands the connection to TLS, as this device's server.
  Future<SecureSocket> secure(SecurityContext context) =>
      SecureSocket.secureServer(socket, context, bufferedData: head);

  /// Everything that arrives, starting with the bytes already read.
  Stream<Uint8List> get input {
    late final StreamController<Uint8List> c;
    c = StreamController<Uint8List>(
      onListen: () {
        c.add(head);
        _sub
          ..onData(c.add)
          ..onError(c.addError)
          ..onDone(c.close);
        _sub.resume();
      },
      onPause: _sub.pause,
      onResume: _sub.resume,
      onCancel: _sub.cancel,
    );
    return c.stream;
  }
}

// --------------------------------------------------------- sealed lanes

/// Fresh random bytes from the system's secure generator.
Uint8List randomBytes(int n) {
  final r = math.Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

Uint8List _hmac(List<int> key, List<List<int>> parts) =>
    Uint8List.fromList(Hmac(sha256, key).convert([for (final p in parts) ...p]).bytes);

Uint8List _sidBytes(String sid) =>
    Uint8List.fromList([for (var i = 0; i < 32; i += 2) int.parse(sid.substring(i, i + 2), radix: 16)]);

/// One direction of a data connection, sealed with ChaCha20-Poly1305 under a
/// key only the two ends of the session know.
///
/// The session key travels in the offer, inside TLS. Each lane mixes in its
/// own random nonce, so every lane has its own key and counts its own chunks
/// from zero. The counter goes in the chunk header (where 1.0 had its xxh64
/// checksum), so a retried chunk never reuses a nonce.
class SealedLane {
  SealedLane._(Uint8List laneKey) : _aead = ChaChaPoly(laneKey);

  final ChaChaPoly _aead;
  int _counter = 0;

  static const tag = ChaChaPoly.tagLength;
  static const _helloLength = 16 + 16 + 32;
  static final _keyLabel = utf8.encode('hyperlane v2 lane key');
  static final _helloLabel = utf8.encode('hyperlane v2 lane hello');

  /// The sender's side: a new lane and the hello frame that opens it.
  static (SealedLane, Uint8List) open(String sid, Uint8List sessionKey) {
    final nonce = randomBytes(16);
    final sidBytes = _sidBytes(sid);
    final mac = _hmac(sessionKey, [_helloLabel, sidBytes, nonce]);
    final frame = Uint8List(5 + _helloLength);
    ByteData.sublistView(frame)
      ..setUint8(0, FrameType.lane)
      ..setUint32(1, _helloLength);
    frame
      ..setRange(5, 21, sidBytes)
      ..setRange(21, 37, nonce)
      ..setRange(37, 69, mac);
    return (SealedLane._(_hmac(sessionKey, [_keyLabel, nonce])), frame);
  }

  /// Reads the body of a lane hello: the session id it names.
  static Future<({String sid, Uint8List nonce, Uint8List mac})> readHello(ByteReader r) async {
    final h = await readFrameHeader(r);
    if (h.type != FrameType.lane || h.length != _helloLength) {
      throw const ProtocolException('bad lane hello');
    }
    final b = await r.read(_helloLength);
    final sid = b.sublist(0, 16).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return (sid: sid, nonce: Uint8List.fromList(b.sublist(16, 32)), mac: Uint8List.fromList(b.sublist(32)));
  }

  /// The receiver's side: checks the hello against the session key. Null
  /// when the hello does not prove the key.
  static SealedLane? accept(String sid, Uint8List sessionKey, Uint8List nonce, Uint8List mac) {
    final want = _hmac(sessionKey, [_helloLabel, _sidBytes(sid), nonce]);
    var diff = 0;
    for (var i = 0; i < want.length; i++) {
      diff |= want[i] ^ mac[i];
    }
    if (diff != 0) return null;
    return SealedLane._(_hmac(sessionKey, [_keyLabel, nonce]));
  }

  static Uint8List _nonce(int counter) {
    final n = Uint8List(12);
    ByteData.sublistView(n).setUint64(4, counter);
    return n;
  }

  /// Encrypts `data[0, job.length)` in place and returns the frame header
  /// to send before it and the tag to send after it. Works in slices, so
  /// the lane's sockets keep moving meanwhile.
  Future<(Uint8List header, Uint8List tag)> seal(Job job, Uint8List data) async {
    final counter = _counter++; // taken now: each call gets its own nonce
    final header = encodeChunkHeader(job, counter, extra: tag);
    final t = await _aead.sealAsync(_nonce(counter), data, 0, job.length, aad: header);
    return (header, t);
  }

  /// Checks and decrypts `data[0, ch.dataLength)` in place. False when the
  /// chunk was damaged or forged; the data is then garbage.
  Future<bool> unseal(ChunkHeader ch, Uint8List data, Uint8List tagBytes) {
    final header = encodeChunkHeader(Job(ch.jobId, ch.segments), ch.hash, extra: tag);
    return _aead.openAsync(_nonce(ch.hash), data, 0, ch.dataLength, tagBytes, aad: header);
  }
}

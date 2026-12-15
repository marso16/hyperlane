import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'byte_reader.dart';
import 'crypto/device_key.dart';
import 'errors.dart';
import 'protocol.dart';
import 'secure_link.dart';

/// Pairing two devices by comparing a 6-digit code.
///
/// Runs over TLS, after both keys are known: the initiator's from its signed
/// greeting, the responder's from its certificate.
///
/// 1. The initiator sends a commitment to a random number (`pair`).
/// 2. The responder answers with its own random number (`pair-nonce`).
/// 3. The initiator reveals its number (`pair-reveal`); the responder checks
///    it against the commitment.
/// 4. Both show the same code, made from both ids and both numbers. Each
///    user taps MATCH or NO MATCH (`pair-ok` / `pair-no`), and the devices
///    are paired only when both did.
///
/// A device in the middle would have to fix its number on one side before
/// learning the other side's, so its two codes agree only by chance: one in
/// a million.
class Pairing {
  Pairing._(this._socket, this._reader, this.peer, this.incoming);

  /// Identifies this pairing between the engine and the UI.
  final String id = newId();

  /// The other device. Its id is the one its key proves.
  final PeerInfo peer;

  /// True on the device that was asked.
  final bool incoming;

  /// The code to compare, `123456` style.
  late final String code;

  final SecureSocket _socket;
  final ByteReader _reader;
  final _local = Completer<bool>();
  final _result = Completer<bool>();
  String? _reason;

  /// How long the users have to compare codes.
  static const timeout = Duration(minutes: 2);

  /// Completes with true once both users tapped MATCH, false otherwise.
  Future<bool> get result => _result.future;

  /// Why it ended without pairing, once [result] is false.
  String? get reason => _reason;

  /// This user's answer: the codes match, or not.
  void answer(bool match) {
    if (!_local.isCompleted) _local.complete(match);
  }

  void cancel() => answer(false);

  static final _commitLabel = utf8.encode('hyperlane v2 pair commit');
  static final _codeLabel = utf8.encode('hyperlane v2 pair code');

  /// The code both devices show. [initiator] and [responder] are ids.
  static String codeFor(String initiator, String responder, List<int> nI, List<int> nR) {
    final h = sha256.convert([
      ..._codeLabel,
      ...utf8.encode(initiator),
      ...utf8.encode(responder),
      ...nI,
      ...nR,
    ]).bytes;
    final n = ByteData.sublistView(Uint8List.fromList(h)).getUint32(0) % 1000000;
    return n.toString().padLeft(6, '0');
  }

  /// Asks the device at [host]:[port] to pair. Returns once the code is
  /// known, then waits for both answers in the background.
  static Future<Pairing> start({
    required InternetAddress host,
    required int port,
    required PeerInfo me,
    required DeviceKey key,
    String? expectId,
    String? expectName,
  }) async {
    final link = await connectSecure(host, port, expectId: expectId, expectName: expectName);
    final socket = link.socket;
    final reader = ByteReader(socket, highWater: 64 * 1024);
    try {
      final mine = randomBytes(32);
      socket.add(encodeJsonFrame({
        't': 'pair',
        'v': Hl.protocolVersion,
        'from': me.toJson(),
        'proof': proofFor(key, link.peerCertDer),
        'commit': base64.encode(sha256.convert([..._commitLabel, ...mine]).bytes),
      }));
      await socket.flush();
      final reply = await readJsonFrame(reader).timeout(const Duration(seconds: 15));
      if (reply['t'] == 'pair-no') throw TransferFailed(_why(reply, 'The other device refused to pair.'));
      if (reply['t'] != 'pair-nonce') throw const TransferFailed('The other device did not answer like Hyperlane does.');
      final peer = PeerInfo.fromJson(reply['from']);
      if (peer.id != link.peerId) throw PeerMismatch(expectName);
      final theirs = _nonce(reply['n']);
      socket.add(encodeJsonFrame({'t': 'pair-reveal', 'n': base64.encode(mine)}));
      await socket.flush();
      final pairing = Pairing._(socket, reader, peer, false)..code = codeFor(me.id, peer.id, mine, theirs);
      unawaited(pairing._decide());
      return pairing;
    } catch (_) {
      socket.destroy();
      await reader.cancel();
      rethrow;
    }
  }

  /// Answers a `pair` greeting from the device [peerId]. Returns once the
  /// code is known, then waits for both answers in the background.
  static Future<Pairing> respond({
    required SecureSocket socket,
    required ByteReader reader,
    required Map<String, Object?> hello,
    required String peerId,
    required PeerInfo me,
  }) async {
    final peer = PeerInfo.fromJson(hello['from']);
    if (peer.id != peerId) throw const ProtocolException('pairing from a borrowed id');
    if (hello['v'] != Hl.protocolVersion) throw const ProtocolException('other version');
    final commit = base64.decode(hello['commit'] as String);
    final mine = randomBytes(32);
    socket.add(encodeJsonFrame({'t': 'pair-nonce', 'n': base64.encode(mine), 'from': me.toJson()}));
    await socket.flush();
    final reveal = await readJsonFrame(reader).timeout(const Duration(seconds: 15));
    if (reveal['t'] != 'pair-reveal') throw const ProtocolException('expected reveal');
    final theirs = _nonce(reveal['n']);
    final expected = sha256.convert([..._commitLabel, ...theirs]).bytes;
    var diff = commit.length ^ expected.length;
    for (var i = 0; i < expected.length && i < commit.length; i++) {
      diff |= commit[i] ^ expected[i];
    }
    if (diff != 0) throw const ProtocolException('the revealed number does not match its commitment');
    final pairing = Pairing._(socket, reader, peer, true)..code = codeFor(peer.id, me.id, theirs, mine);
    unawaited(pairing._decide());
    return pairing;
  }

  static Uint8List _nonce(Object? v) {
    final n = base64.decode(v as String);
    if (n.length != 32) throw const ProtocolException('bad pairing number');
    return n;
  }

  static String _why(Map<String, Object?> m, String fallback) {
    final w = m['why'];
    return w is String && w.isNotEmpty ? w : fallback;
  }

  /// Waits for both answers: ours from [answer], theirs from the socket.
  Future<void> _decide() async {
    final remote = Completer<bool>();
    unawaited(() async {
      try {
        final m = await readJsonFrame(_reader);
        if (!remote.isCompleted) remote.complete(m['t'] == 'pair-ok');
      } catch (_) {
        if (!remote.isCompleted) remote.complete(false);
      }
    }());
    final clock = Timer(timeout, () {
      _reason ??= 'Nobody answered in time.';
      answer(false);
      if (!remote.isCompleted) remote.complete(false);
    });
    try {
      // The other side may say no before this user answers.
      final first = await Future.any([_local.future.then((v) => (local: true, ok: v)), remote.future.then((v) => (local: false, ok: v))]);
      if (!first.local && !first.ok) {
        _reason ??= '${peer.name} said the codes do not match, or closed the window.';
        answer(false);
        _finish(false);
        return;
      }
      final mine = await _local.future;
      try {
        _socket.add(encodeJsonFrame({'t': mine ? 'pair-ok' : 'pair-no'}));
        await _socket.flush();
      } catch (_) {}
      if (!mine) {
        _reason ??= 'You said the codes do not match.';
        _finish(false);
        return;
      }
      final theirs = await remote.future;
      if (!theirs) _reason ??= '${peer.name} said the codes do not match, or closed the window.';
      _finish(theirs);
    } finally {
      clock.cancel();
    }
  }

  void _finish(bool paired) {
    if (!_result.isCompleted) _result.complete(paired);
    // Let the last answer go out before hanging up.
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      _socket.destroy();
      unawaited(_reader.cancel());
    });
  }
}

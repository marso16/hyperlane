import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/pairing.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/secure_link.dart';
import 'package:hyperlane/engine/messages.dart';
import 'package:hyperlane/engine/worker.dart';

const alice = PeerInfo(id: '', name: 'Alice', os: 'WIN');
const bob = PeerInfo(id: '', name: 'Bob', os: 'AND');

/// Two engine workers in this isolate pairing over loopback.
void main() {
  late EngineWorker a;
  late EngineWorker b;
  late StreamController<EngineEvent> aEvents;
  late StreamController<EngineEvent> bEvents;
  late DeviceKey aKey;
  late DeviceKey bKey;
  late int bPort;

  setUp(() async {
    aKey = DeviceKey.generate();
    bKey = DeviceKey.generate();
    aEvents = StreamController.broadcast();
    bEvents = StreamController.broadcast();
    a = EngineWorker(aEvents.add);
    b = EngineWorker(bEvents.add);
    final aStarted = aEvents.stream.firstWhere((e) => e is ServerStarted);
    final bStarted = bEvents.stream.firstWhere((e) => e is ServerStarted);
    a.handle(StartServer(alice, 0, key: aKey));
    b.handle(StartServer(bob, 0, key: bKey));
    await aStarted;
    bPort = (await bStarted as ServerStarted).port;
  });

  tearDown(() async {
    await a.shutdown();
    await b.shutdown();
  });

  Future<(PairCode, PairCode)> codes({String? expectId}) async {
    final aCode = aEvents.stream.firstWhere((e) => e is PairCode);
    final bCode = bEvents.stream.firstWhere((e) => e is PairCode);
    a.handle(StartPair(id: 'p1', host: '127.0.0.1', port: bPort, me: alice, expectId: expectId ?? bKey.id, peerName: 'Bob'));
    return (await aCode.timeout(const Duration(seconds: 10)) as PairCode, await bCode.timeout(const Duration(seconds: 10)) as PairCode);
  }

  test('both screens show the same code, and both MATCH pairs them', () async {
    final (ac, bc) = await codes();
    expect(ac.code, matches(RegExp(r'^\d{6}$')));
    expect(ac.code, bc.code);
    expect(ac.incoming, isFalse);
    expect(bc.incoming, isTrue);
    expect(ac.peer.id, bKey.id);
    expect(ac.peer.name, 'Bob');
    expect(bc.peer.id, aKey.id);
    expect(bc.peer.name, 'Alice');

    final aDone = aEvents.stream.firstWhere((e) => e is PairDone);
    final bDone = bEvents.stream.firstWhere((e) => e is PairDone);
    a.handle(AnswerPair(ac.id, true));
    // Alice waits for Bob.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    b.handle(AnswerPair(bc.id, true));
    final ad = await aDone.timeout(const Duration(seconds: 5)) as PairDone;
    final bd = await bDone.timeout(const Duration(seconds: 5)) as PairDone;
    expect(ad.paired, isTrue);
    expect(bd.paired, isTrue);
    expect(ad.peer!.id, bKey.id);
    expect(bd.peer!.id, aKey.id);
  });

  test('NO MATCH on either side pairs nobody, and the other side is told', () async {
    final (ac, bc) = await codes();
    final aDone = aEvents.stream.firstWhere((e) => e is PairDone);
    final bDone = bEvents.stream.firstWhere((e) => e is PairDone);
    a.handle(AnswerPair(ac.id, true));
    b.handle(AnswerPair(bc.id, false));
    final ad = await aDone.timeout(const Duration(seconds: 5)) as PairDone;
    final bd = await bDone.timeout(const Duration(seconds: 5)) as PairDone;
    expect(ad.paired, isFalse);
    expect(ad.reason, contains('Bob said the codes do not match'));
    expect(bd.paired, isFalse);
  });

  test('a NO MATCH before the other side answers closes both at once', () async {
    final (ac, _) = await codes();
    final bDone = bEvents.stream.firstWhere((e) => e is PairDone);
    a.handle(AnswerPair(ac.id, false));
    final bd = await bDone.timeout(const Duration(seconds: 5)) as PairDone;
    expect(bd.paired, isFalse);
    expect(bd.reason, contains('Alice'));
  });

  test('pairing with a device whose key is not the one listed fails at once', () async {
    final done = aEvents.stream.firstWhere((e) => e is PairDone);
    a.handle(StartPair(id: 'p2', host: '127.0.0.1', port: bPort, me: alice, expectId: DeviceKey.generate().id, peerName: 'Bob'));
    final d = await done.timeout(const Duration(seconds: 10)) as PairDone;
    expect(d.paired, isFalse);
    expect(d.reason, contains('not Bob'));
  });

  test('the responder refuses a revealed number that does not match the commitment', () async {
    final link = await connectSecure(InternetAddress.loopbackIPv4, bPort, expectId: bKey.id);
    final closed = Completer<void>();
    link.socket.listen((_) {}, onDone: closed.complete, onError: (Object _) => closed.complete());
    final committed = randomBytes(32);
    link.socket.add(encodeJsonFrame({
      't': 'pair',
      'v': Hl.protocolVersion,
      'from': PeerInfo(id: aKey.id, name: 'Alice', os: 'WIN').toJson(),
      'proof': proofFor(aKey, link.peerCertDer),
      'commit': base64.encode(sha256.convert([...utf8.encode('hyperlane v2 pair commit'), ...committed]).bytes),
    }));
    await link.socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // A different number than the one committed to: a device in the middle
    // trying to steer the code after seeing the other side's number.
    link.socket.add(encodeJsonFrame({'t': 'pair-reveal', 'n': base64.encode(randomBytes(32))}));
    await link.socket.flush();
    final codeShown = bEvents.stream.firstWhere((e) => e is PairCode).timeout(const Duration(seconds: 2));
    await expectLater(codeShown, throwsA(isA<TimeoutException>()));
    await closed.future.timeout(const Duration(seconds: 5));
    link.socket.destroy();
  });

  test('the code depends on both devices and both numbers', () {
    final n1 = randomBytes(32), n2 = randomBytes(32);
    final c = Pairing.codeFor('a' * 32, 'b' * 32, n1, n2);
    expect(Pairing.codeFor('a' * 32, 'b' * 32, n1, n2), c);
    final others = {
      Pairing.codeFor('c' * 32, 'b' * 32, n1, n2),
      Pairing.codeFor('a' * 32, 'c' * 32, n1, n2),
      Pairing.codeFor('a' * 32, 'b' * 32, randomBytes(32), n2),
      Pairing.codeFor('a' * 32, 'b' * 32, n1, randomBytes(32)),
    };
    // Each differs from c, barring a one-in-a-million coincidence.
    expect(others.contains(c), isFalse);
  });
}

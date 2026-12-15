import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/byte_reader.dart';
import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/errors.dart';
import 'package:hyperlane/core/ping.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/receiver.dart';
import 'package:hyperlane/core/secure_link.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:path/path.dart' as p;

import 'test_keys.dart';

/// Passes bytes through and keeps a copy of everything sent to the receiver.
class Tap {
  Tap(this.target);
  final int target;
  late final ServerSocket _server;
  final seen = BytesBuilder(copy: false);

  Future<int> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((a) async {
      final b = await Socket.connect(InternetAddress.loopbackIPv4, target);
      a.listen((d) {
        seen.add(Uint8List.fromList(d));
        b.add(d);
      }, onDone: b.destroy, onError: (Object _) => b.destroy());
      b.listen(a.add, onDone: a.destroy, onError: (Object _) => a.destroy());
    });
    return _server.port;
  }

  Future<void> close() => _server.close();
}

bool hasBytes(Uint8List hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  late Directory tmp;
  late TransferServer server;
  late int port;
  final offers = <IncomingOffer>[];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hl_secure_');
    offers.clear();
    server = TransferServer(
      me: peerOf(receiverKey, 'Receiver'),
      key: receiverKey,
      onOffer: (o) async {
        offers.add(o);
        return ReceiveDecision.accept(p.join(tmp.path, 'inbox'));
      },
    );
    port = await server.start(port: 0, address: InternetAddress.loopbackIPv4);
  });

  tearDown(() async {
    await server.stop();
    await tmp.delete(recursive: true);
  });

  SendItem item(String name, List<int> bytes) {
    final f = File(p.join(tmp.path, name))..writeAsBytesSync(bytes);
    return SendItem(path: f.path, relativePath: name, size: bytes.length);
  }

  group('device key', () {
    test('survives saving, and its id is its public key', () {
      final k = DeviceKey.generate();
      final again = DeviceKey.fromJson(jsonDecode(jsonEncode(k.toJson())))!;
      expect(again.id, k.id);
      expect(again.certDer, k.certDer);
      expect(DeviceKey.pointOfCert(k.certDer), k.publicPoint);
      expect(isValidId(k.id), isTrue);
      expect(DeviceKey.generate().id, isNot(k.id));
    });

    test('signatures check out only for the right key and message', () {
      final k = DeviceKey.generate();
      final sig = k.sign(utf8.encode('hello'));
      expect(DeviceKey.verify(k.publicPoint, utf8.encode('hello'), sig), isTrue);
      expect(DeviceKey.verify(k.publicPoint, utf8.encode('hellO'), sig), isFalse);
      expect(DeviceKey.verify(DeviceKey.generate().publicPoint, utf8.encode('hello'), sig), isFalse);
    });

    test('a damaged key file is not loaded', () {
      final json = DeviceKey.generate().toJson();
      final other = DeviceKey.generate().toJson();
      expect(DeviceKey.fromJson({'d': other['d'], 'cert': json['cert']}), isNull);
      expect(DeviceKey.fromJson({'d': 'AAAA', 'cert': json['cert']}), isNull);
      expect(DeviceKey.fromJson('nonsense'), isNull);
    });
  });

  test('nothing of the files or their names can be read on the wire', () async {
    final tap = Tap(port);
    final tapPort = await tap.start();
    // Text that would be easy to spot if it crossed in the clear.
    final marker = utf8.encode('HYPERLANE-PLAINTEXT-MARKER-');
    final body = <int>[for (var i = 0; i < 40000; i++) ...marker];
    final task = SendTask(
      host: InternetAddress.loopbackIPv4,
      port: tapPort,
      items: [item('secret-holiday-plans.txt', body)],
      me: peerOf(senderKey, 'Sender'),
      key: senderKey,
      expectId: receiverKey.id,
      streams: 2,
      chunkSize: 1024 * 1024,
    );
    await task.run();
    await tap.close();
    final wire = tap.seen.takeBytes();
    expect(wire.length, greaterThan(body.length));
    expect(hasBytes(wire, marker), isFalse);
    expect(hasBytes(wire, utf8.encode('secret-holiday-plans')), isFalse);
    expect(hasBytes(wire, utf8.encode('Sender')), isFalse);
    expect(File(p.join(tmp.path, 'inbox', 'secret-holiday-plans.txt')).readAsBytesSync(), body);
  });

  test('a device with another key at the address is refused', () async {
    final task = SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: [item('a.txt', [1, 2, 3])],
      me: peerOf(senderKey, 'Sender'),
      key: senderKey,
      expectId: DeviceKey.generate().id,
      peerName: 'My laptop',
    );
    await expectLater(task.run(), throwsA(isA<PeerMismatch>().having((e) => e.reason, 'reason', contains('My laptop'))));
    expect(offers, isEmpty);
  });

  test('an offer naming another device than the one that signed it is refused', () async {
    final task = SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: [item('a.txt', [1, 2, 3])],
      // Claims to be the receiver's paired phone, but signs with its own key.
      me: PeerInfo(id: DeviceKey.generate().id, name: 'Your phone', os: 'AND'),
      key: senderKey,
    );
    await expectLater(task.run(), throwsA(isA<TransferFailed>().having((e) => e.reason, 'reason', contains('not signed'))));
    expect(offers, isEmpty);
  });

  test('the offer reaches the receiver with the id the sender proved', () async {
    await SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: [item('a.txt', [1, 2, 3])],
      me: peerOf(senderKey, 'Sender'),
      key: senderKey,
    ).run();
    expect(offers.single.from.id, senderKey.id);
  });

  test('a data lane that cannot prove the session key is closed', () async {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
    final (_, hello) = SealedLane.open(newId(), randomBytes(32));
    s.add(hello);
    await s.flush();
    await expectLater(s.drain<void>().timeout(const Duration(seconds: 5)), completes);
    s.destroy();
  });

  test('Connect by IP checks that the answer comes from the key it names', () async {
    final info = await pingPeer(InternetAddress.loopbackIPv4, port: port, me: peerOf(senderKey, 'Sender'));
    expect(info.id, receiverKey.id);
    expect(info.name, 'Receiver');
  });

  group('Hyperlane 1.0 devices', () {
    test('are told to update when they ping or offer', () async {
      Future<Map<String, Object?>> ask(Map<String, Object?> msg) async {
        final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
        final r = ByteReader(s, highWater: 64 * 1024);
        s.add(encodeJsonFrame(msg));
        await s.flush();
        final reply = await readJsonFrame(r).timeout(const Duration(seconds: 5));
        s.destroy();
        await r.cancel();
        return reply;
      }

      const old = PeerInfo(id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', name: 'Old phone', os: 'AND');
      final pong = await ask({'t': 'ping', 'v': 1, 'from': old.toJson()});
      expect(pong['t'], 'pong');
      expect(pong['v'], 2); // 1.0 then says "update both apps"
      final refused = await ask({
        't': 'offer',
        'v': 1,
        'sid': newId(),
        'from': old.toJson(),
        'files': [
          {'path': 'a.txt', 'size': 3},
        ],
      });
      expect(refused['t'], 'error');
      expect(refused['why'], contains('Update this app'));
      expect(offers, isEmpty);
    });

    test('are named as outdated when this device sends to them', () async {
      // A stand-in for a 1.0 receiver: plain frames only.
      final old = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      old.listen((s) async {
        final r = ByteReader(s, highWater: 64 * 1024);
        try {
          final m = await readJsonFrame(r);
          if (m['t'] == 'ping') {
            s.add(encodeJsonFrame({
              't': 'pong',
              'v': 1,
              'from': const PeerInfo(id: 'x', name: 'Old', os: 'WIN').toJson(),
            }));
            await s.flush();
          }
        } catch (_) {}
        s.destroy();
      });
      addTearDown(old.close);
      final task = SendTask(
        host: InternetAddress.loopbackIPv4,
        port: old.port,
        items: [item('a.txt', [1, 2, 3])],
        me: peerOf(senderKey, 'Sender'),
        key: senderKey,
        peerName: 'Old PC',
      );
      await expectLater(task.run(), throwsA(isA<PeerOutdated>().having((e) => e.reason, 'reason', contains('Old PC'))));
    });
  });
}

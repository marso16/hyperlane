import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/discovery.dart';
import 'package:hyperlane/core/errors.dart';
import 'package:hyperlane/core/ping.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/receiver.dart';

import 'test_keys.dart';

final lo = InternetAddress.loopbackIPv4;

Future<int> freeUdpPort() async {
  final s = await RawDatagramSocket.bind(lo, 0);
  final p = s.port;
  s.close();
  return p;
}

PeerInfo peer(String name) => PeerInfo(id: newId(), name: name, os: 'LNX');

Future<List<DiscoveredDevice>> waitFor(
  Discovery d,
  bool Function(List<DiscoveredDevice>) test, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  if (test(d.devices)) return d.devices;
  return d.changes.firstWhere(test).timeout(timeout);
}

void main() {
  test('two devices find each other', () async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final a = Discovery(
      me: peer('Alpha PC'),
      transferPort: 5001,
      port: pa,
      useMulticast: false,
      extraTargets: [(lo, pb)],
    );
    final b = Discovery(
      me: peer('Beta Phone'),
      transferPort: 5002,
      port: pb,
      useMulticast: false,
      extraTargets: [(lo, pa)],
    );
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await a.start();
    await b.start();

    final seenByA = await waitFor(a, (l) => l.isNotEmpty);
    final seenByB = await waitFor(b, (l) => l.isNotEmpty);
    expect(seenByA.single.info.name, 'Beta Phone');
    expect(seenByA.single.port, 5002);
    expect(seenByA.single.address, lo);
    expect(seenByB.single.info.name, 'Alpha PC');
  });

  test('a silent device is found through the direct reply', () async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    // Only A announces; B never sends a round of its own (long interval).
    final a = Discovery(
      me: peer('Announcer'),
      transferPort: 5001,
      port: pa,
      useMulticast: false,
      extraTargets: [(lo, pb)],
    );
    final b = Discovery(
      me: peer('Quiet'),
      transferPort: 5002,
      port: pb,
      useMulticast: false,
      interval: const Duration(hours: 1),
    );
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await b.start();
    await a.start();
    final seen = await waitFor(a, (l) => l.isNotEmpty);
    expect(seen.single.info.name, 'Quiet');
  });

  test('devices expire, manual ones stay, junk and self are ignored', () async {
    final pa = await freeUdpPort();
    final pb = await freeUdpPort();
    final me = peer('Me');
    final a = Discovery(
      me: me,
      transferPort: 5001,
      port: pa,
      useMulticast: false,
      expiry: const Duration(milliseconds: 1500),
    );
    final b = Discovery(
      me: peer('Leaver'),
      transferPort: 5002,
      port: pb,
      useMulticast: false,
      extraTargets: [(lo, pa)],
    );
    addTearDown(a.dispose);
    await a.start();
    await b.start();
    await waitFor(a, (l) => l.length == 1);

    a.addManual(peer('Typed in'), InternetAddress('10.0.0.9'), Hl.transferPort);
    expect(a.devices.map((d) => d.info.name), containsAll(['Leaver', 'Typed in']));

    // Junk, a foreign app and our own echo must change nothing.
    final s = await RawDatagramSocket.bind(lo, 0);
    s.send(utf8.encode('not json'), lo, pa);
    s.send(utf8.encode(jsonEncode({'app': 'other', 'v': 1, 'id': newId(), 'port': 1})), lo, pa);
    s.send(utf8.encode(jsonEncode({'app': 'hyperlane', 'v': 1, 'id': me.id, 'name': 'Me', 'os': 'LNX', 'port': 9})), lo, pa);
    s.close();

    await b.dispose();
    final left = await waitFor(a, (l) => l.length == 1, timeout: const Duration(seconds: 6));
    expect(left.single.info.name, 'Typed in');
    expect(left.single.manual, isTrue);

    a.remove(left.single.id);
    expect(a.devices, isEmpty);
  });

  test('ping answers with the device identity', () async {
    const me = PeerInfo(id: 'srv', name: 'Server box', os: 'WIN');
    final server = TransferServer(
      me: me,
      key: receiverKey,
      onOffer: (_) async => const ReceiveDecision.decline(),
    );
    final port = await server.start(port: 0, address: lo);
    addTearDown(server.stop);

    final info = await pingPeer(lo, port: port, me: peer('Client'));
    expect(info.name, 'Server box');
    expect(info.os, 'WIN');

    final closed = await freeUdpPort(); // almost surely no TCP listener there
    await expectLater(
      pingPeer(lo, port: closed, me: peer('Client')),
      throwsA(isA<TransferFailed>()),
    );
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:path/path.dart' as p;

const alice = PeerInfo(id: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', name: 'Alice', os: 'WIN');
const bob = PeerInfo(id: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', name: 'Bob', os: 'AND');

/// Both ends run in real background isolates, talking over loopback.
void main() {
  late Directory tmp;
  late TransferEngine sender;
  late TransferEngine receiver;
  late int port;
  late List<SendItem> items;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hl_engine_');
    final rng = Random(7);
    final src = Directory(p.join(tmp.path, 'src'))..createSync();
    items = [];
    for (final (name, size) in [('big.bin', 20 * 1024 * 1024 + 13), ('a.txt', 900), ('empty', 0)]) {
      final f = File(p.join(src.path, name));
      final bytes = Uint8List(size);
      for (var i = 0; i < size; i += 97) {
        bytes[i] = rng.nextInt(256);
      }
      f.writeAsBytesSync(bytes);
      items.add(await SendItem.fromFile(f.path, relativePath: 'set/$name'));
    }
    sender = TransferEngine();
    receiver = TransferEngine();
    port = await receiver.startServer(bob, 0);
  });

  tearDown(() async {
    await sender.dispose();
    await receiver.dispose();
    await tmp.delete(recursive: true);
  });

  StartSend send(String id) => StartSend(
        id: id,
        host: '127.0.0.1',
        port: port,
        items: items,
        me: alice,
        streams: 3,
      );

  test('accepted transfer completes with progress and identical files', () async {
    final save = p.join(tmp.path, 'inbox');
    final receiverEvents = <EngineEvent>[];
    final senderEvents = <EngineEvent>[];
    final offered = Completer<OfferReceived>();
    final received = Completer<TransferCompleted>();
    final sent = Completer<TransferCompleted>();

    receiver.events.listen((e) {
      receiverEvents.add(e);
      if (e is OfferReceived) offered.complete(e);
      if (e is TransferCompleted) received.complete(e);
    });
    sender.events.listen((e) {
      senderEvents.add(e);
      if (e is TransferCompleted) sent.complete(e);
      if (e is TransferStopped) sent.completeError(e.reason);
    });

    sender.command(send('s1'));
    final offer = await offered.future.timeout(const Duration(seconds: 10));
    expect(offer.from.name, 'Alice');
    expect(offer.files.map((f) => f.path), ['set/big.bin', 'set/a.txt', 'set/empty']);
    receiver.command(AnswerOffer(offer.id, save));

    final r = await received.future.timeout(const Duration(seconds: 30));
    final s = await sent.future.timeout(const Duration(seconds: 30));
    final total = items.fold(0, (sum, i) => sum + i.size);
    expect(r.bytes, total);
    expect(s.bytes, total);
    expect(r.savedPaths.length, 3);
    for (var i = 0; i < items.length; i++) {
      expect(
        File(r.savedPaths[i]).readAsBytesSync(),
        File(items[i].path).readAsBytesSync(),
        reason: items[i].relativePath,
      );
    }

    expect(senderEvents.whereType<TransferRolling>().single.id, 's1');
    expect(receiverEvents.whereType<TransferRolling>().single.id, offer.id);
    for (final events in [senderEvents, receiverEvents]) {
      final progress = events.whereType<TransferProgress>().toList();
      expect(progress, isNotEmpty);
      expect(progress.last.bytes, total);
      final finished = {for (final p in progress) ...p.finishedFiles};
      expect(finished, {0, 1, 2});
    }
  });

  test('declined offer stops the sender as declined', () async {
    receiver.events.listen((e) {
      if (e is OfferReceived) receiver.command(AnswerOffer(e.id, null));
    });
    final stopped = sender.events.firstWhere((e) => e is TransferStopped);
    sender.command(send('s2'));
    final e = await stopped.timeout(const Duration(seconds: 10)) as TransferStopped;
    expect(e.kind, StopKind.declined);
  });

  test('sender cancelling before an answer withdraws the offer', () async {
    final withdrawn = receiver.events.firstWhere((e) => e is OfferWithdrawn);
    final offered = receiver.events.firstWhere((e) => e is OfferReceived);
    final stopped = sender.events.firstWhere((e) => e is TransferStopped);
    sender.command(send('s3'));
    await offered.timeout(const Duration(seconds: 10));
    sender.command(const CancelTransfer('s3'));
    expect((await stopped.timeout(const Duration(seconds: 10)) as TransferStopped).kind,
        StopKind.cancelled);
    await withdrawn.timeout(const Duration(seconds: 10));
  });

  test('unreachable device fails with a readable reason', () async {
    final dead = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = dead.port;
    await dead.close();
    final stopped = sender.events.firstWhere((e) => e is TransferStopped);
    sender.command(StartSend(
      id: 's4',
      host: '127.0.0.1',
      port: deadPort,
      items: items,
      me: alice,
      streams: 2,
    ));
    final e = await stopped.timeout(const Duration(seconds: 15)) as TransferStopped;
    expect(e.kind, StopKind.failed);
    expect(e.reason, contains('Could not reach'));
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:hyperlane/engine/messages.dart';
import 'package:hyperlane/engine/worker.dart';
import 'package:path/path.dart' as p;

import '../core/loopback_test.dart' show randomBytes;
import '../core/resume_loopback_test.dart' show Relay;

const alice = PeerInfo(id: 'alice-device', name: 'Alice', os: 'WIN');
const bob = PeerInfo(id: 'bob-device', name: 'Bob', os: 'AND');

/// Two engine workers in this isolate, so a test can sit between them.
void main() {
  late Directory tmp;
  late List<SendItem> items;
  late EngineWorker sender;
  late EngineWorker receiver;
  late StreamController<EngineEvent> sent;
  late StreamController<EngineEvent> received;
  late int port;
  const fast = [Duration(milliseconds: 50), Duration(milliseconds: 50)];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hl_wresume_');
    final src = Directory(p.join(tmp.path, 'src'))..createSync();
    final f = File(p.join(src.path, 'big.bin'))..writeAsBytesSync(randomBytes(30 * 1024 * 1024, 4));
    items = [SendItem(path: f.path, relativePath: 'big.bin', size: f.lengthSync())];
    sent = StreamController.broadcast();
    received = StreamController.broadcast();
    sender = EngineWorker(sent.add, retryDelays: fast);
    receiver = EngineWorker(received.add, retryDelays: fast);
    final started = received.stream.firstWhere((e) => e is ServerStarted);
    receiver.handle(StartServer(bob, 0, stateDir: p.join(tmp.path, 'bob')));
    port = (await started as ServerStarted).port;
    received.stream.listen((e) {
      if (e is OfferReceived) receiver.handle(AnswerOffer(e.id, p.join(tmp.path, 'inbox')));
    });
  });

  tearDown(() async {
    await sender.shutdown();
    await receiver.shutdown();
    await tmp.delete(recursive: true);
  });

  /// Holds the link at 12 MB so the transfer cannot finish, then cuts it
  /// once the receiver has saved the first 8 MB chunk. Needs one lane: with
  /// several, no chunk is complete by 12 MB.
  void cutOnceSaved(Relay relay) {
    relay.freezeAfter = 12 * 1024 * 1024;
    received.stream
        .firstWhere((e) => e is TransferProgress && e.bytes >= 8 * 1024 * 1024)
        .then((_) => relay.cut());
  }

  Future<void> expectIntact() async {
    final got = File(p.join(tmp.path, 'inbox', 'big.bin'));
    expect(await got.readAsBytes(), await File(items.single.path).readAsBytes());
  }

  test('a dropped connection reconnects by itself and finishes', () async {
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.cutAfter = 10 * 1024 * 1024;
    final senderLog = <EngineEvent>[];
    final receiverLog = <EngineEvent>[];
    sent.stream.listen(senderLog.add);
    received.stream.listen(receiverLog.add);

    // The relay lets the retry through untouched: cutAfter is used up.
    final done = sent.stream.firstWhere((e) => e is TransferCompleted || e is TransferStopped);
    sender.handle(StartSend(id: 'one', host: '127.0.0.1', port: relayPort, items: items, me: alice, streams: 3));
    final end = await done.timeout(const Duration(seconds: 30));
    expect(end, isA<TransferCompleted>());
    expect(senderLog.whereType<TransferReconnecting>(), isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(receiverLog.whereType<OfferReceived>(), hasLength(1), reason: 'asked once');
    expect(receiverLog.whereType<TransferResumed>(), hasLength(1));
    expect(receiverLog.last, isA<TransferCompleted>());
    await expectIntact();
    await relay.close();
  });

  test('when the device stays away the send waits, then resumes at its new address', () async {
    final relay = Relay(port);
    final relayPort = await relay.start();
    cutOnceSaved(relay);
    // The relay goes away with the connection: retries find nobody there.
    sent.stream.where((e) => e is TransferReconnecting).first.then((_) => relay.close());

    final parked = sent.stream.firstWhere((e) => e is TransferStopped);
    sender.handle(StartSend(id: 'two', host: '127.0.0.1', port: relayPort, items: items, me: alice, streams: 1));
    final stop = await parked.timeout(const Duration(seconds: 30)) as TransferStopped;
    expect(stop.kind, StopKind.interrupted);

    // The device came back on another address (here: no relay at all).
    final done = sent.stream.firstWhere((e) => e is TransferCompleted || e is TransferStopped);
    sender.handle(ResumeSend('two', host: '127.0.0.1', port: port));
    expect(await done.timeout(const Duration(seconds: 30)), isA<TransferCompleted>());
    await expectIntact();
  });

  test('cancelling a waiting send tells the receiver to drop the partial files', () async {
    final relay = Relay(port);
    final relayPort = await relay.start();
    cutOnceSaved(relay);
    sent.stream.where((e) => e is TransferReconnecting).first.then((_) => relay.close());

    final parked = sent.stream.firstWhere((e) => e is TransferStopped);
    sender.handle(StartSend(id: 'three', host: '127.0.0.1', port: relayPort, items: items, me: alice, streams: 1));
    await parked.timeout(const Duration(seconds: 30));
    final inbox = Directory(p.join(tmp.path, 'inbox'));
    bool hasParts() => inbox.listSync().any((e) => e.path.endsWith('.hlpart'));
    expect(hasParts(), isTrue);

    // The device shows up at its real address; then the user gives up.
    sender.handle(RetargetSend('three', '127.0.0.1', port));
    final cancelled = sent.stream.firstWhere((e) => e is TransferStopped);
    sender.handle(const CancelTransfer('three'));
    expect((await cancelled as TransferStopped).kind, StopKind.cancelled);
    for (var i = 0; i < 100 && hasParts(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(hasParts(), isFalse);
  });
}

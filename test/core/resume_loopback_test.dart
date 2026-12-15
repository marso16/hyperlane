import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/errors.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/receiver.dart';
import 'package:hyperlane/core/resume.dart';
import 'package:hyperlane/core/secure_link.dart' show connectSecure, proofFor;
import 'package:hyperlane/core/sender.dart';
import 'package:path/path.dart' as p;

import 'loopback_test.dart' show randomBytes;
import 'test_keys.dart';

final me = peerOf(senderKey, 'Sender');

/// A TCP relay between sender and receiver that can cut the link (both
/// ends see the connection close) or freeze it (nothing gets through, but
/// nobody is told: a Wi-Fi that died without a goodbye).
class Relay {
  Relay(this.target);
  final int target;
  late final ServerSocket _server;
  final _pairs = <(Socket, Socket)>[];
  int forwarded = 0;
  int? cutAfter;
  int? freezeAfter;
  bool frozen = false;

  Future<int> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_accept);
    return _server.port;
  }

  Future<void> _accept(Socket a) async {
    final Socket b;
    try {
      b = await Socket.connect(InternetAddress.loopbackIPv4, target);
    } catch (_) {
      a.destroy();
      return;
    }
    _pairs.add((a, b));
    void pipe(Socket from, Socket to, bool counted) {
      from.listen(
        (d) {
          if (frozen) return;
          try {
            to.add(d);
          } catch (_) {}
          if (!counted) return;
          forwarded += d.length;
          if (cutAfter != null && forwarded >= cutAfter!) {
            cutAfter = null;
            cut();
          }
          if (freezeAfter != null && forwarded >= freezeAfter!) {
            freezeAfter = null;
            frozen = true;
          }
        },
        onDone: to.destroy,
        onError: (Object _) => to.destroy(),
      );
    }

    pipe(a, b, true);
    pipe(b, a, false);
  }

  void cut() {
    for (final (a, b) in _pairs) {
      a.destroy();
      b.destroy();
    }
    _pairs.clear();
  }

  Future<void> close() async {
    await _server.close();
    cut();
  }
}

void main() {
  late Directory tmp;
  late Directory inbox;
  late List<SendItem> items;
  late TransferServer server;
  late int port;
  late int offersAsked;
  late List<ReceiveSession> sessions;
  late ResumeStore store;

  Future<void> startServer({Duration heartbeat = Heartbeat.every, Duration lost = Heartbeat.lost}) async {
    store = ResumeStore(p.join(tmp.path, 'state'));
    server = TransferServer(
      me: peerOf(receiverKey, 'Receiver', 'AND'),
      key: receiverKey,
      onOffer: (o) async {
        offersAsked++;
        return ReceiveDecision.accept(inbox.path);
      },
      onSession: sessions.add,
      store: store,
      heartbeat: heartbeat,
      lostAfter: lost,
    );
    port = await server.start(port: 0, address: InternetAddress.loopbackIPv4);
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hl_resume_');
    inbox = Directory(p.join(tmp.path, 'inbox'));
    final src = Directory(p.join(tmp.path, 'src'))..createSync();
    items = [];
    for (final (name, size, seed) in [('movie.bin', 24 * 1024 * 1024 + 5, 1), ('note.txt', 3000, 2), ('pic.jpg', 70000, 3)]) {
      final f = File(p.join(src.path, name))..writeAsBytesSync(randomBytes(size, seed));
      items.add(SendItem(path: f.path, relativePath: 'trip/$name', size: size));
    }
    offersAsked = 0;
    sessions = [];
  });

  tearDown(() async {
    await server.stop();
    await tmp.delete(recursive: true);
  });

  SendTask task(int port, {String? sid, bool resume = false, void Function(List<Segment>)? onChunk,
      void Function(List<Segment>)? onHave, Duration heartbeat = Heartbeat.every, Duration lost = Heartbeat.lost}) {
    return SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: items,
      me: me,
      key: senderKey,
      streams: 3,
      chunkSize: 1024 * 1024,
      sessionId: sid,
      resume: resume,
      onChunk: onChunk,
      onHave: onHave,
      heartbeat: heartbeat,
      lostAfter: lost,
    );
  }

  Future<void> expectIntact() async {
    for (final i in items) {
      final got = File(p.join(inbox.path, i.relativePath));
      expect(await got.readAsBytes(), await File(i.path).readAsBytes(), reason: i.relativePath);
    }
    final leftovers = inbox.listSync(recursive: true).where((e) => e.path.endsWith('.hlpart'));
    expect(leftovers, isEmpty);
  }

  int sum(List<Segment> s) => s.fold(0, (n, x) => n + x.length);

  test('a dropped connection resumes without resending what arrived', () async {
    await startServer();
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.cutAfter = 9 * 1024 * 1024;

    final first = task(relayPort);
    await expectLater(first.run(), throwsA(isA<TransferInterrupted>()));
    await expectLater(sessions.single.result, throwsA(isA<TransferInterrupted>()));
    final kept = sessions.single.received;
    expect(kept, greaterThan(0));
    expect(inbox.listSync(recursive: true).any((e) => e.path.endsWith('.hlpart')), isTrue);

    final had = <Segment>[];
    final resent = <Segment>[];
    await task(port, sid: first.sessionId, resume: true, onHave: had.addAll, onChunk: resent.addAll).run();
    expect(offersAsked, 1, reason: 'a resume is not asked about again');
    // The first session's count, now final (a write in flight when the
    // link dropped may have landed after it was read above).
    expect(sum(had), sessions.first.received, reason: 'the record matches what is on disk');
    expect(sum(had), greaterThanOrEqualTo(kept));
    expect(sum(had) + sum(resent), first.total, reason: 'nothing is sent twice');
    expect(sessions.last.resumed, isTrue);
    await expectIntact();
    expect((await store.meta(first.sessionId))!.complete, isTrue);
    await relay.close();
  });

  test('a link that goes silent is noticed by the heartbeat', () async {
    const beat = Duration(milliseconds: 100), lost = Duration(milliseconds: 600);
    await startServer(heartbeat: beat, lost: lost);
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.freezeAfter = 6 * 1024 * 1024;

    final clock = Stopwatch()..start();
    final first = task(relayPort, heartbeat: beat, lost: lost);
    await expectLater(first.run(), throwsA(isA<TransferInterrupted>()));
    await expectLater(sessions.single.result, throwsA(isA<TransferInterrupted>()));
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
    await relay.close();

    await task(port, sid: first.sessionId, resume: true, heartbeat: beat, lost: lost).run();
    await expectIntact();
  });

  test('the same files sent again as a new transfer continue the partial files', () async {
    await startServer();
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.cutAfter = 9 * 1024 * 1024;
    final first = task(relayPort);
    await expectLater(first.run(), throwsA(isA<TransferInterrupted>()));
    await sessions.single.result.catchError((_) => const ReceiveResult(savedPaths: [], bytes: 0, elapsed: Duration.zero));
    await relay.close();

    // The sender's app restarted: a new session, so the receiver asks again.
    final had = <Segment>[];
    final again = task(port, onHave: had.addAll);
    await again.run();
    expect(offersAsked, 2);
    expect(sum(had), greaterThan(0));
    await expectIntact();
    expect(await store.meta(first.sessionId), isNull, reason: 'the old record moved to the new session');
  });

  test('discarding an interrupted receive deletes its partial files', () async {
    await startServer();
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.cutAfter = 9 * 1024 * 1024;
    final first = task(relayPort);
    await expectLater(first.run(), throwsA(isA<TransferInterrupted>()));
    await sessions.single.result.catchError((_) => const ReceiveResult(savedPaths: [], bytes: 0, elapsed: Duration.zero));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    await server.discard(first.sessionId);
    expect(inbox.listSync(recursive: true).where((e) => e.path.endsWith('.hlpart')), isEmpty);
    expect(await store.meta(first.sessionId), isNull);
    await relay.close();
  });

  test('a sender that gives up tells the receiver to forget', () async {
    await startServer();
    final relay = Relay(port);
    final relayPort = await relay.start();
    relay.cutAfter = 9 * 1024 * 1024;
    final first = task(relayPort);
    await expectLater(first.run(), throwsA(isA<TransferInterrupted>()));
    await sessions.single.result.catchError((_) => const ReceiveResult(savedPaths: [], bytes: 0, elapsed: Duration.zero));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // The 1.0 way, unsigned and in the clear, is ignored.
    final plain = await Socket.connect(InternetAddress.loopbackIPv4, port);
    plain.add(encodeJsonFrame({'t': 'forget', 'sid': first.sessionId, 'from': me.toJson()}));
    await plain.flush();
    await plain.close();
    // So is one signed by another device.
    Future<void> forget(DeviceKey key) async {
      final link = await connectSecure(InternetAddress.loopbackIPv4, port);
      link.socket.add(encodeJsonFrame({
        't': 'forget',
        'sid': first.sessionId,
        'proof': proofFor(key, link.peerCertDer),
      }));
      await link.socket.flush();
      await link.socket.close();
    }

    await forget(DeviceKey.generate());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await store.meta(first.sessionId), isNotNull);

    await forget(senderKey);
    for (var i = 0; i < 50 && await store.meta(first.sessionId) != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await store.meta(first.sessionId), isNull);
    expect(inbox.listSync(recursive: true).where((e) => e.path.endsWith('.hlpart')), isEmpty);
    await relay.close();
  });

  test('a resume after everything arrived just hears done', () async {
    await startServer();
    final first = task(port);
    await first.run();
    final resent = <Segment>[];
    final r = await task(port, sid: first.sessionId, resume: true, onChunk: resent.addAll).run();
    expect(resent, isEmpty);
    expect(r.bytes, first.total);
    expect(sessions, hasLength(1));
  });

  test('two transfers of the same name into one folder never collide', () async {
    await startServer();
    final a = File(p.join(tmp.path, 'a.txt'))..writeAsBytesSync(randomBytes(400000, 11));
    final b = File(p.join(tmp.path, 'b.txt'))..writeAsBytesSync(randomBytes(500000, 12));
    // A leftover partial file from an unfinished transfer is not touched.
    inbox.createSync(recursive: true);
    final stale = File(p.join(inbox.path, 'same.txt.hlpart'))..writeAsStringSync('keep me');

    SendTask one(File f) => SendTask(
          host: InternetAddress.loopbackIPv4,
          port: port,
          items: [SendItem(path: f.path, relativePath: 'same.txt', size: f.lengthSync())],
          me: me,
          key: senderKey,
        );
    await Future.wait([one(a).run(), one(b).run()]);

    final names = inbox.listSync().map((e) => p.basename(e.path)).toSet();
    expect(names, containsAll(['same (1).txt', 'same (2).txt', 'same.txt.hlpart']));
    expect(stale.readAsStringSync(), 'keep me');
    final contents = {
      for (final n in ['same (1).txt', 'same (2).txt']) File(p.join(inbox.path, n)).lengthSync(),
    };
    expect(contents, {400000, 500000});
  });

  test('a full disk reads as a full disk', () {
    final e = FileSystemException('write failed', '/x', OSError('No space', Platform.isWindows ? 112 : 28));
    expect(diskFullMessage(e), contains('ran out of storage'));
    expect(diskFullMessage(const FileSystemException('nope')), isNull);
    expect(diskFullMessage(Uint8List(0)), isNull);
  });
}

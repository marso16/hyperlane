import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/errors.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/receiver.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:path/path.dart' as p;

const me = PeerInfo(id: 'test', name: 'Test sender', os: 'LNX');

Uint8List randomBytes(int n, int seed) {
  final r = Random(seed);
  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    out[i] = r.nextInt(256);
  }
  return out;
}

/// Builds a source folder: one big file, an empty file, many small files in
/// sub-folders, and two files with the same relative name.
Future<List<SendItem>> makeSource(Directory src, {int bigSize = 24 * 1024 * 1024 + 777}) async {
  final items = <SendItem>[];
  Future<void> add(String rel, Uint8List data, [String? sendAs]) async {
    final f = File(p.join(src.path, rel));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(data);
    items.add(SendItem(path: f.path, relativePath: sendAs ?? rel, size: data.length));
  }

  await add('big.bin', randomBytes(bigSize, 1));
  await add('empty.txt', Uint8List(0));
  for (var i = 0; i < 150; i++) {
    await add('photos/day${i % 3}/img_$i.jpg', randomBytes(1000 + i * 37, 100 + i));
  }
  await add('a/dup.txt', randomBytes(5000, 7), 'dup.txt');
  await add('b/dup.txt', randomBytes(6000, 8), 'dup.txt');
  return items;
}

class Harness {
  Harness(this.decide);

  final OfferHandler decide;
  late final TransferServer server;
  late final int port;
  final sessions = <ReceiveSession>[];

  Future<void> start() async {
    server = TransferServer(me: me, onOffer: decide, onSession: sessions.add);
    port = await server.start(port: 0, address: InternetAddress.loopbackIPv4);
  }

  SendTask task(List<SendItem> items, {int streams = 4, int chunk = 1024 * 1024,
      void Function(int, int)? onProgress}) {
    return SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: items,
      me: me,
      streams: streams,
      chunkSize: chunk,
      onProgress: onProgress,
    );
  }
}

Future<List<String>> listFiles(Directory d) async => [
      await for (final e in d.list(recursive: true))
        if (e is File) p.relative(e.path, from: d.path).replaceAll(r'\', '/'),
    ]..sort();

void main() {
  late Directory tmp;
  late Directory src;
  late Directory dst;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('hl_loop');
    src = await Directory(p.join(tmp.path, 'src')).create();
    dst = await Directory(p.join(tmp.path, 'dst')).create();
  });
  tearDown(() => tmp.delete(recursive: true));

  test('sends everything intact over parallel lanes', () async {
    final items = await makeSource(src);
    // A file that already exists at the destination must not be overwritten.
    await File(p.join(dst.path, 'big.bin')).writeAsString('keep me');

    final h = Harness((offer) async {
      expect(offer.from.name, 'Test sender');
      expect(offer.files, hasLength(items.length));
      return ReceiveDecision.accept(dst.path);
    });
    await h.start();

    final progress = <int>[];
    final task = h.task(items, onProgress: (s, t) => progress.add(s));
    final result = await task.run();
    final received = await h.sessions.single.result;

    final total = items.fold(0, (s, i) => s + i.size);
    expect(result.bytes, total);
    expect(received.bytes, total);
    expect(progress.last, total);
    expect(progress, orderedEquals([...progress]..sort()));

    final files = await listFiles(dst);
    expect(files.where((f) => f.endsWith('.hlpart')), isEmpty);
    expect(files, containsAll(['big.bin', 'big (1).bin', 'empty.txt', 'dup.txt', 'dup (1).txt']));
    expect(await File(p.join(dst.path, 'big.bin')).readAsString(), 'keep me');

    // Byte-for-byte comparison of every file.
    for (var i = 0; i < items.length; i++) {
      final want = await File(items[i].path).readAsBytes();
      final got = await File(received.savedPaths[i]).readAsBytes();
      expect(got, want, reason: items[i].relativePath);
    }
    await h.server.stop();
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('declined offers write nothing', () async {
    final items = await makeSource(src, bigSize: 1000);
    final h = Harness((_) async => const ReceiveDecision.decline());
    await h.start();
    await expectLater(h.task(items).run(), throwsA(isA<OfferDeclined>()));
    expect(await listFiles(dst), isEmpty);
    await h.server.stop();
  });

  test('a corrupted chunk is detected and resent', () async {
    final items = await makeSource(src, bigSize: 5 * 1024 * 1024);
    final h = Harness((_) async => ReceiveDecision.accept(dst.path));
    await h.start();
    final task = h.task(items)..debugCorruptOnce.addAll({0, 2, 3});
    await task.run();
    final saved = (await h.sessions.single.result).savedPaths.first;
    expect(await File(saved).readAsBytes(), await File(items.first.path).readAsBytes());
    await h.server.stop();
  });

  test('sender cancel stops both sides and cleans up', () async {
    final items = await makeSource(src, bigSize: 48 * 1024 * 1024);
    final h = Harness((_) async => ReceiveDecision.accept(dst.path));
    await h.start();
    late SendTask task;
    task = h.task(items, streams: 2, onProgress: (sent, _) {
      if (sent > 6 * 1024 * 1024) task.cancel();
    });
    await expectLater(task.run(), throwsA(isA<TransferCancelled>()));
    await expectLater(h.sessions.single.result, throwsA(isA<TransferCancelled>()));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect((await listFiles(dst)).where((f) => f.endsWith('.hlpart')), isEmpty);
    await h.server.stop();
  });

  test('receiver cancel is reported to the sender', () async {
    final items = await makeSource(src, bigSize: 48 * 1024 * 1024);
    final h = Harness((_) async => ReceiveDecision.accept(dst.path));
    await h.start();
    final task = h.task(items, streams: 2, onProgress: (sent, _) {
      if (sent > 6 * 1024 * 1024 && h.sessions.isNotEmpty) h.sessions.single.cancel();
    });
    final err = await task.run().then<Object?>((_) => null, onError: (Object e) => e);
    expect(err, isA<TransferCancelled>());
    await h.server.stop();
  });
}

// Loopback throughput benchmark for the transfer engine.
//
//   dart compile exe tool/bench.dart -o /tmp/hl_bench && /tmp/hl_bench [sizeMB] [lanes]
//
// Sends one random file of sizeMB (default 2048) from this machine to itself
// and prints the speed. Loopback has no network limit, so this measures the
// engine itself: disk reads, checksums and writes. The receiver runs in its
// own isolate (thread), as it would on a separate device.
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/receiver.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:hyperlane/core/xxh64.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final sizeMb = args.isNotEmpty ? int.parse(args[0]) : 2048;
  final lanes = args.length > 1 ? int.parse(args[1]) : Hl.defaultStreams;
  final tmp = await Directory.systemTemp.createTemp('hl_bench');
  try {
    final src = File(p.join(tmp.path, 'payload.bin'));
    stdout.write('Writing $sizeMb MB test file... ');
    final sink = src.openWrite();
    final rnd = Random(1);
    final block = Uint8List(8 << 20);
    for (var i = 0; i < block.length; i++) {
      block[i] = rnd.nextInt(256);
    }
    for (var written = 0; written < sizeMb << 20; written += block.length) {
      block[0] = written >> 20; // make blocks differ
      sink.add(Uint8List.fromList(block));
    }
    await sink.close();
    stdout.writeln('done');

    // Raw checksum speed, for reference.
    final sw = Stopwatch()..start();
    var h = 0;
    for (var i = 0; i < 32; i++) {
      h ^= Xxh64.hash(block);
    }
    final hashMBs = 32 * 8 / (sw.elapsedMicroseconds / 1e6);
    stdout.writeln('xxh64: ${hashMBs.toStringAsFixed(0)} MB/s (${h & 1})');

    final dst = await Directory(p.join(tmp.path, 'dst')).create();
    final ready = ReceivePort();
    final receiver = await Isolate.spawn(_receiver, (ready.sendPort, dst.path));
    final port = await ready.first as int;
    final task = SendTask(
      host: InternetAddress.loopbackIPv4,
      port: port,
      items: [await SendItem.fromFile(src.path)],
      me: const PeerInfo(id: 'bench', name: 'bench', os: 'LNX'),
      streams: lanes,
    );
    final r = await task.run();
    final mbs = r.bytes / (1 << 20) / (r.elapsed.inMicroseconds / 1e6);
    stdout.writeln('transfer: $sizeMb MB over $lanes lanes in '
        '${(r.elapsed.inMilliseconds / 1000).toStringAsFixed(2)} s = '
        '${mbs.toStringAsFixed(0)} MB/s');
    receiver.kill();
  } finally {
    await tmp.delete(recursive: true);
  }
}

Future<void> _receiver((SendPort, String) args) async {
  final (reply, dst) = args;
  final server = TransferServer(
    me: const PeerInfo(id: 'recv', name: 'recv', os: 'LNX'),
    onOffer: (_) async => ReceiveDecision.accept(dst),
  );
  reply.send(await server.start(port: 0, address: InternetAddress.loopbackIPv4));
}

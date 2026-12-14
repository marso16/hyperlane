import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/planner.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/resume.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ByteRanges', () {
    test('merges overlapping and touching ranges', () {
      final r = ByteRanges()
        ..add(10, 10) // 10..20
        ..add(30, 5) // 30..35
        ..add(20, 10) // touches both: 10..35
        ..add(0, 2);
      expect(r.toList(), [0, 2, 10, 35]);
      expect(r.covered, 27);
    });

    test('lists the gaps', () {
      final r = ByteRanges()
        ..add(10, 10)
        ..add(40, 10);
      expect(r.missing(60), [(0, 10), (20, 20), (50, 10)]);
      expect(ByteRanges.full(60).missing(60), isEmpty);
      expect(ByteRanges().missing(5), [(0, 5)]);
    });

    test('rejects ranges from the other side that do not fit', () {
      expect(() => ByteRanges.parse([0, 10, 5, 20], 100), throwsA(isA<ProtocolException>()));
      expect(() => ByteRanges.parse([0, 200], 100), throwsA(isA<ProtocolException>()));
      expect(() => ByteRanges.parse([3], 100), throwsA(isA<ProtocolException>()));
      expect(ByteRanges.parse([0, 10, 20, 30], 100).covered, 20);
    });
  });

  test('HaveMap round trips through JSON', () {
    final sizes = [100, 0, 50, 5000000];
    final have = HaveMap(sizes);
    have.files[0] = ByteRanges.full(100);
    have.files[3].add(0, 1000);
    have.files[3].add(2000, 500);
    final back = HaveMap.parse(have.toJson(), sizes);
    expect(back.files[0].coversAll(100), isTrue);
    expect(back.files[2].isEmpty, isTrue);
    expect(back.files[3].toList(), [0, 1000, 2000, 2500]);
    expect(back.bytes, 100 + 1500);
    expect(() => HaveMap.parse({'done': 'AA==', 'parts': []}, [1, 2, 3, 4, 5, 6, 7, 8, 9]),
        throwsA(isA<ProtocolException>()));
  });

  test('the planner only plans what is missing', () {
    final sizes = [10 * 1024 * 1024, 500, 700];
    final have = HaveMap(sizes);
    have.files[0].add(0, 4 * 1024 * 1024); // first 4 MB of the big file
    have.files[1] = ByteRanges.full(500);
    final jobs = planJobs(sizes, chunkSize: 4 * 1024 * 1024, smallFile: 1024, have: have);
    final segs = [for (final j in jobs) ...j.segments];
    expect(segs.where((s) => s.fileIndex == 1), isEmpty);
    expect(segs.where((s) => s.fileIndex == 0).map((s) => s.offset), [4 * 1024 * 1024, 8 * 1024 * 1024]);
    final planned = segs.fold(0, (s, x) => s + x.length);
    expect(planned, sizes[0] - 4 * 1024 * 1024 + 700);
  });

  group('ResumeStore', () {
    late Directory tmp;
    late ResumeStore store;
    const files = [OfferFile(path: 'a.bin', size: 1000), OfferFile(path: 'b.txt', size: 10)];
    const sid = '0123456789abcdef0123456789abcdef';

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('hl_store_');
      store = ResumeStore(p.join(tmp.path, 'resume'));
    });
    tearDown(() => tmp.delete(recursive: true));

    ResumeMeta meta({DateTime? created, String sid = sid}) => ResumeMeta(
          sid: sid,
          peerId: 'peer',
          fingerprint: filesFingerprint(files),
          count: files.length,
          created: created ?? DateTime.now(),
          saveDir: tmp.path,
        );

    test('saves, loads and matches by device and files', () async {
      final have = HaveMap([1000, 10])..files[0].add(0, 300);
      final targets = [p.join(tmp.path, 'a.bin'), p.join(tmp.path, 'b.txt')];
      await store.create(meta(), targets, have);
      final loaded = (await store.load(sid, files))!;
      expect(loaded.targets, targets);
      expect(loaded.have.bytes, 300);
      expect(loaded.meta.saveDir, tmp.path);

      expect(await store.load(sid, [files.first]), isNull, reason: 'different files');
      expect((await store.findMatch('peer', files))?.meta.sid, sid);
      expect(await store.findMatch('someone else', files), isNull);
    });

    test('finished receives leave only a small marker', () async {
      await store.create(meta(), ['x', 'y'], HaveMap([1000, 10]));
      await store.markComplete(meta());
      expect((await store.meta(sid))!.complete, isTrue);
      expect(await store.load(sid, files), isNull);
      expect(await store.findMatch('peer', files), isNull);
    });

    test('expired records go, with their partial files', () async {
      final part = File(p.join(tmp.path, 'a.bin.hlpart'))..writeAsStringSync('half');
      await store.create(
        meta(created: DateTime.now().subtract(const Duration(days: 4))),
        [p.join(tmp.path, 'a.bin'), p.join(tmp.path, 'b.txt')],
        HaveMap([1000, 10]),
      );
      const fresh = 'fedcba9876543210fedcba9876543210';
      await store.create(meta(sid: fresh), ['p', 'q'], HaveMap([1000, 10]));
      await store.prune();
      expect(await store.meta(sid), isNull);
      expect(part.existsSync(), isFalse);
      expect(await store.meta(fresh), isNotNull);
    });
  });
}

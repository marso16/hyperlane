import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/planner.dart';
import 'package:hyperlane/core/protocol.dart';

void main() {
  const mb = 1024 * 1024;

  test('big files are sliced into chunk-size jobs', () {
    final jobs = planJobs([20 * mb], chunkSize: 8 * mb);
    expect(jobs.map((j) => j.segments.single), [
      const Segment(0, 0, 8 * mb),
      const Segment(0, 8 * mb, 8 * mb),
      const Segment(0, 16 * mb, 4 * mb),
    ]);
  });

  test('small files are bundled, empty files skipped', () {
    final jobs = planJobs([100, 0, 200, 300], chunkSize: 8 * mb);
    expect(jobs, hasLength(1));
    expect(jobs.single.segments, const [
      Segment(0, 0, 100),
      Segment(2, 0, 200),
      Segment(3, 0, 300),
    ]);
    expect(jobs.single.length, 600);
  });

  test('bundles respect the chunk size and segment cap', () {
    final sizes = List.filled(10, 400 * 1024); // 10 x 400 KB
    final jobs = planJobs(sizes, chunkSize: mb, smallFile: 512 * 1024);
    expect(jobs.every((j) => j.length <= mb), isTrue);
    expect(jobs.expand((j) => j.segments).length, 10);

    final many = planJobs(List.filled(10, 1), maxSegments: 4);
    expect(many.map((j) => j.segments.length), [4, 4, 2]);
  });

  test('every byte is covered exactly once, ids are sequential', () {
    final sizes = [5 * mb + 3, 10, mb, 0, 17 * mb, 999];
    final jobs = planJobs(sizes, chunkSize: 4 * mb);
    final covered = List.filled(sizes.length, 0);
    for (final j in jobs) {
      for (final s in j.segments) {
        covered[s.fileIndex] += s.length;
      }
    }
    expect(covered, sizes);
    expect(jobs.map((j) => j.id), List.generate(jobs.length, (i) => i));
  });
}

import 'protocol.dart';
import 'resume.dart';

/// Splits files into jobs.
///
/// * Files of at least [smallFile] bytes are cut into [chunkSize] slices, one
///   job each, so several connections can work on one big file at once.
/// * Smaller files are bundled whole into shared jobs of up to [chunkSize]
///   bytes, so thousands of photos do not each pay a network round-trip.
/// * Empty files produce no jobs; the receiver creates them directly.
/// * With [have] (a resumed transfer), only the missing ranges are planned.
List<Job> planJobs(
  List<int> fileSizes, {
  int chunkSize = Hl.chunkSize,
  int smallFile = Hl.smallFile,
  int maxSegments = Hl.maxSegments,
  HaveMap? have,
}) {
  assert(chunkSize > 0 && smallFile <= chunkSize);
  final jobs = <Job>[];
  var bundle = <Segment>[];
  var bundleBytes = 0;

  void flush() {
    if (bundle.isEmpty) return;
    jobs.add(Job(jobs.length, bundle));
    bundle = <Segment>[];
    bundleBytes = 0;
  }

  for (var i = 0; i < fileSizes.length; i++) {
    final size = fileSizes[i];
    if (size == 0) continue;
    final gaps = have == null ? [(0, size)] : have.files[i].missing(size);
    for (final (start, length) in gaps) {
      if (length < smallFile) {
        if (bundleBytes + length > chunkSize || bundle.length >= maxSegments) flush();
        bundle.add(Segment(i, start, length));
        bundleBytes += length;
      } else {
        for (var off = start; off < start + length; off += chunkSize) {
          final end = start + length;
          final len = end - off < chunkSize ? end - off : chunkSize;
          jobs.add(Job(jobs.length, [Segment(i, off, len)]));
        }
      }
    }
  }
  flush();
  return jobs;
}

import 'protocol.dart';

/// Splits files into jobs.
///
/// * Files of at least [smallFile] bytes are cut into [chunkSize] slices, one
///   job each, so several connections can work on one big file at once.
/// * Smaller files are bundled whole into shared jobs of up to [chunkSize]
///   bytes, so thousands of photos do not each pay a network round-trip.
/// * Empty files produce no jobs; the receiver creates them directly.
List<Job> planJobs(
  List<int> fileSizes, {
  int chunkSize = Hl.chunkSize,
  int smallFile = Hl.smallFile,
  int maxSegments = Hl.maxSegments,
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
    if (size < smallFile) {
      if (bundleBytes + size > chunkSize || bundle.length >= maxSegments) flush();
      bundle.add(Segment(i, 0, size));
      bundleBytes += size;
    } else {
      for (var off = 0; off < size; off += chunkSize) {
        final len = size - off < chunkSize ? size - off : chunkSize;
        jobs.add(Job(jobs.length, [Segment(i, off, len)]));
      }
    }
  }
  flush();
  return jobs;
}

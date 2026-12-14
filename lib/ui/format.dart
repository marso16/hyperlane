import 'dart:math' as math;

import '../core/speed.dart';

export '../core/speed.dart' show formatBytes;

/// Splits a byte count into number and unit, so the number can be drawn big
/// and the unit small: `(84.2, MB)`.
(String, String) splitBytes(num bytes) {
  final s = formatBytes(bytes);
  final i = s.lastIndexOf(' ');
  return (s.substring(0, i), s.substring(i + 1));
}

/// `1 H 4 MIN`, `3 MIN 10 S`, `42 S`.
String formatDuration(Duration d) {
  final s = math.max(0, d.inSeconds);
  if (s >= 3600) return '${s ~/ 3600} H ${(s % 3600) ~/ 60} MIN';
  if (s >= 60) return '${s ~/ 60} MIN ${s % 60} S';
  return '$s S';
}

/// `NOW`, `5 MIN AGO`, `3 H AGO`, `2 D AGO`, or a date for older entries.
String formatAgo(DateTime when, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(when);
  if (d.inMinutes < 1) return 'NOW';
  if (d.inHours < 1) return '${d.inMinutes} MIN AGO';
  if (d.inDays < 1) return '${d.inHours} H AGO';
  if (d.inDays < 7) return '${d.inDays} D AGO';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${when.year}-${two(when.month)}-${two(when.day)}';
}

/// `1 FILE`, `12 FILES`.
String fileCount(int n) => n == 1 ? '1 FILE' : '$n FILES';

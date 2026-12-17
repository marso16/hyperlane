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

/// `1 h 4 min`, `3 min 10 s`, `42 s`.
String formatDuration(Duration d) {
  final s = math.max(0, d.inSeconds);
  if (s >= 3600) return '${s ~/ 3600} h ${(s % 3600) ~/ 60} min';
  if (s >= 60) return '${s ~/ 60} min ${s % 60} s';
  return '$s s';
}

/// `just now`, `5 min ago`, `3 h ago`, `2 days ago`, or a date for older entries.
String formatAgo(DateTime when, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(when);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  if (d.inDays < 7) return d.inDays == 1 ? 'yesterday' : '${d.inDays} days ago';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${when.year}-${two(when.month)}-${two(when.day)}';
}

/// `1 file`, `12 files`.
String fileCount(int n) => n == 1 ? '1 file' : '$n files';

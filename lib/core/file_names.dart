import 'dart:io';

import 'package:path/path.dart' as p;

const _reserved = {
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

final _illegal = RegExp(r'[\x00-\x1F<>:"|?*\\/]');

/// Cleans one path component so it is safe on both Windows and Android.
String sanitizeComponent(String name) {
  var s = name.replaceAll(_illegal, '_');
  // Windows silently drops trailing dots and spaces.
  s = s.replaceAll(RegExp(r'[. ]+$'), '');
  s = s.trimLeft();
  if (s.isEmpty || s == '.' || s == '..') return '';
  final stem = s.split('.').first.toUpperCase();
  if (_reserved.contains(stem)) s = '_$s';
  if (s.length > 200) {
    final ext = p.extension(s);
    final keep = ext.length < 20 ? ext : '';
    s = s.substring(0, 200 - keep.length) + keep;
  }
  return s;
}

/// Turns a sender-supplied relative path into safe path components.
///
/// The sender is not trusted: absolute paths, drive letters, `..` and empty
/// parts are all dropped, so a received file can never land outside the save
/// folder. Returns at least one component.
List<String> sanitizeRelativePath(String raw) {
  final parts = raw
      .split(RegExp(r'[\\/]+'))
      .map(sanitizeComponent)
      .where((c) => c.isNotEmpty)
      .toList();
  // Keep folder depth reasonable.
  if (parts.length > 32) parts.removeRange(0, parts.length - 32);
  return parts.isEmpty ? ['file'] : parts;
}

/// Returns a path inside [dir] for [parts] that does not exist yet, has no
/// unfinished `.hlpart` beside it, and is not in [taken], adding " (1)",
/// " (2)" ... before the extension when needed.
String uniquePath(String dir, List<String> parts, {Set<String>? taken}) {
  final folder = p.joinAll([dir, ...parts.sublist(0, parts.length - 1)]);
  final name = parts.last;
  final ext = p.extension(name);
  final stem = ext.isEmpty ? name : name.substring(0, name.length - ext.length);

  bool free(String path) {
    final key = path.toLowerCase(); // Windows and most Android storage ignore case.
    if (taken != null && taken.contains(key)) return false;
    bool gone(String x) =>
        FileSystemEntity.typeSync(x, followLinks: false) == FileSystemEntityType.notFound;
    // A partial file may belong to a receive that can still be resumed.
    return gone(path) && gone('$path.hlpart');
  }

  var candidate = p.join(folder, name);
  for (var n = 1; !free(candidate); n++) {
    candidate = p.join(folder, '$stem ($n)$ext');
  }
  taken?.add(candidate.toLowerCase());
  return candidate;
}

/// True when [path] is [dir] or inside it, after normalizing.
bool isInside(String dir, String path) {
  final d = p.normalize(p.absolute(dir));
  final f = p.normalize(p.absolute(path));
  return p.isWithin(d, f);
}

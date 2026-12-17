import 'dart:io';

import 'transfer_hub.dart';

/// Turns a command-line argument, dropped path, or `file://` URI into a local
/// filesystem path, or null when it is not a file or folder (for example an
/// OS launch flag such as `-psn_...` on macOS).
String? normalizeLaunchPath(String raw, {bool? windows}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri != null && uri.hasScheme && uri.scheme.length > 1) {
    if (uri.scheme != 'file') return null;
    try {
      return uri.toFilePath(windows: windows ?? Platform.isWindows);
    } catch (_) {
      return null;
    }
  }

  if (trimmed.startsWith('-') &&
      FileSystemEntity.typeSync(trimmed) == FileSystemEntityType.notFound) {
    return null;
  }
  return trimmed;
}

/// Loads local file and folder paths onto [hub]'s ramp.
Future<({int offered, int added})> loadPathsOntoRamp(
  TransferHub hub,
  Iterable<String> rawPaths,
) async {
  var offered = 0;
  var added = 0;
  for (final raw in rawPaths) {
    final path = normalizeLaunchPath(raw);
    if (path == null) continue;
    offered++;
    if (await FileSystemEntity.isDirectory(path)) {
      if (await hub.addFolder(path) > 0) added++;
    } else {
      added += await hub.addFiles([path]);
    }
  }
  return (offered: offered, added: added);
}

/// Human-readable feedback for [loadPathsOntoRamp].
String describeLoadedItems(int offered, int added) {
  if (added == 0) {
    return 'Nothing new: already in your hand, empty, or not readable.';
  }
  if (added < offered) {
    return 'Added $added of $offered. The rest were already in your hand or could not be read.';
  }
  return offered == 1
      ? 'In your hand. Pick a device to pass it.'
      : '$offered items in your hand. Pick a device to pass them.';
}

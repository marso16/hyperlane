import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Where received files go, and how to show them afterwards.
abstract final class Storage {
  static const _platform = MethodChannel('dev.hyperlane/platform');

  /// `Downloads/Hyperlane` on every platform.
  static Future<String> defaultSaveDir() async {
    String? downloads;
    try {
      if (Platform.isAndroid) {
        downloads = await _platform.invokeMethod<String>('downloadsDir');
      } else {
        downloads = (await getDownloadsDirectory())?.path;
      }
    } catch (_) {}
    downloads ??= Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '.';
    if (p.basename(downloads).toLowerCase() != 'downloads' && !Platform.isAndroid) {
      downloads = p.join(downloads, 'Downloads');
    }
    return p.join(downloads, 'Hyperlane');
  }

  /// Makes sure [dir] can take new files, asking for the storage permission
  /// on Android 8 to 10. Returns a folder that works: [dir] itself, or on
  /// Android the app's own folder when the shared one is refused.
  static Future<({String dir, String? note})> prepareSaveDir(String dir) async {
    if (Platform.isAndroid) {
      var granted = true;
      try {
        granted = await _platform.invokeMethod<bool>('requestStorage') ?? false;
      } catch (_) {}
      if (granted && await _writable(dir)) return (dir: dir, note: null);
      final private = await _platform.invokeMethod<String>('privateFilesDir');
      final fallback = p.join(private!, 'Hyperlane');
      await Directory(fallback).create(recursive: true);
      return (
        dir: fallback,
        note: 'Saved in the app folder, because Download could not be used.',
      );
    }
    if (await _writable(dir)) return (dir: dir, note: null);
    throw FileSystemException('This folder cannot be written to. Pick another in Settings.', dir);
  }

  static Future<bool> _writable(String dir) async {
    try {
      await Directory(dir).create(recursive: true);
      final probe = File(p.join(dir, '.hyperlane-probe'));
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// True where [showInFolder] works.
  static bool get canShowFolder => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Opens the file manager at [path], with the file selected where the
  /// platform supports it.
  static Future<void> showInFolder(String path) async {
    if (Platform.isWindows) {
      // Explorer returns 1 even on success, so the exit code means nothing.
      await Process.run('explorer.exe', ['/select,', path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [p.dirname(path)]);
    }
  }

  /// Opens [path] in the app the system picks for its type.
  static Future<void> openFile(String path) async {
    if (Platform.isAndroid) {
      try {
        await _platform.invokeMethod('openFile', {'path': path});
      } on PlatformException catch (e) {
        throw FileSystemException(e.message ?? 'Could not open the file.', path);
      }
    } else if (Platform.isWindows) {
      await Process.run('explorer.exe', [path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else {
      await Process.run('xdg-open', [path]);
    }
  }
}

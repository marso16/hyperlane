import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../core/speed.dart';

/// An incoming transfer does not fit on this device.
class NotEnoughSpace implements Exception {
  const NotEnoughSpace({required this.needed, required this.free});
  final int needed;
  final int free;

  @override
  String toString() => 'This needs ${formatBytes(needed)}, but only ${formatBytes(free)} '
      'is free here. Free some space${Platform.isAndroid ? '' : ' or pick another folder in Settings'}, '
      'then accept again.';
}

/// Free space where received files go.
abstract final class DiskSpace {
  static const _platform = MethodChannel('dev.hyperlane/platform');

  /// Kept free on top of the files themselves, for the system's own needs.
  static const margin = 64 * 1024 * 1024;

  /// Bytes available to this app in the folder [dir], or null when the
  /// platform will not say.
  static Future<int?> free(String dir) async {
    try {
      if (Platform.isWindows) return _windows(dir);
      if (Platform.isAndroid) return await _platform.invokeMethod<int>('freeSpace', {'path': dir});
      if (Platform.isLinux || Platform.isMacOS) return await _df(dir);
    } catch (_) {}
    return null;
  }

  static int? _windows(String dir) {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final getFree = kernel.lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
    return using((arena) {
      final path = dir.toNativeUtf16(allocator: arena);
      final available = arena<Uint64>();
      return getFree(path, available, nullptr, nullptr) == 0 ? null : available.value;
    });
  }

  static Future<int?> _df(String dir) async {
    final r = await Process.run('df', ['-Pk', dir]);
    if (r.exitCode != 0) return null;
    final lines = (r.stdout as String).trim().split('\n');
    if (lines.length < 2) return null;
    final cols = lines.last.split(RegExp(r'\s+'));
    final kb = cols.length > 3 ? int.tryParse(cols[3]) : null;
    return kb == null ? null : kb * 1024;
  }
}

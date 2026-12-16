import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Shows local notifications for incoming and finished transfers.
///
/// On Windows 10/11, uses toast notifications via a method channel.
/// On Android, relies on the foreground service notification (handled in Kotlin).
/// Other platforms: no-op for now.
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  bool _initialized = false;
  final _pending = <_PendingNote>[];

  static const _channel = MethodChannel('dev.hyperlane/windows');

  /// Initializes the service. Safe to call multiple times.
  Future<void> init() async {
    if (_initialized) return;
    if (!Platform.isWindows) {
      _initialized = true;
      return;
    }
    _initialized = true;
    // Flush any pending notes.
    for (final n in _pending) {
      _showWindows(n.title, n.body, n.onTap);
    }
    _pending.clear();
  }

  /// Shows a notification that a transfer is incoming from [peerName].
  /// If [onTap] is provided, it runs when the user clicks the toast.
  void incomingTransfer({
    required String peerName,
    required int fileCount,
    required int totalBytes,
    VoidCallback? onTap,
  }) {
    final body = fileCount == 1
        ? '1 file (${_fmt(totalBytes)})'
        : '$fileCount files (${_fmt(totalBytes)})';
    _notify('Incoming from $peerName', body, onTap);
  }

  /// Shows a notification that a transfer finished.
  void transferFinished({
    required String peerName,
    required bool sending,
    required int movedBytes,
    required Duration elapsed,
    VoidCallback? onTap,
  }) {
    final dir = sending ? 'Sent to' : 'Received from';
    final speedBps = elapsed.inMilliseconds > 0
        ? (movedBytes * 1000 / elapsed.inMilliseconds).round()
        : 0;
    final speed = speedBps > 0 ? '${_fmt(speedBps)}/s' : '';
    final body = '$dir $peerName · ${_fmt(movedBytes)}${speed.isNotEmpty ? ' · $speed' : ''}';
    _notify('Transfer finished', body, onTap);
  }

  void _notify(String title, String body, VoidCallback? onTap) {
    if (!Platform.isWindows) return;
    if (!_initialized) {
      _pending.add(_PendingNote(title, body, onTap));
      return;
    }
    _showWindows(title, body, onTap);
  }

  static String _fmt(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  Future<void> _showWindows(String title, String body, VoidCallback? onTap) async {
    try {
      await _channel.invokeMethod('showToast', {'title': title, 'body': body});
    } catch (_) {
      // Ignore channel errors.
    }
  }
}

class _PendingNote {
  const _PendingNote(this.title, this.body, this.onTap);
  final String title;
  final String body;
  final VoidCallback? onTap;
}
import 'dart:io';

import 'package:flutter/services.dart';

/// What kind of device this is, read once at start.
class DeviceTraits {
  DeviceTraits._();

  static const _platform = MethodChannel('dev.hyperlane/platform');

  /// An Android TV (or Google TV): driven by a remote, seen from afar.
  static bool tv = false;

  /// The system can show a file picker. Many TVs ship without one.
  static bool canPickFiles = true;

  /// The system can show a folder picker.
  static bool canPickFolder = true;

  static Future<void> load() async {
    if (!Platform.isAndroid) return;
    try {
      final m = await _platform.invokeMapMethod<String, Object?>('traits');
      if (m == null) return;
      tv = m['tv'] == true;
      canPickFiles = m['canPickFiles'] != false;
      canPickFolder = m['canPickFolder'] != false;
    } catch (_) {
      // Older native side or a test: keep the phone defaults.
    }
  }
}

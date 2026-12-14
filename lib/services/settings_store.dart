import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol.dart';

/// User settings, saved on the device.
class SettingsStore extends ChangeNotifier {
  SettingsStore();

  static const minStreams = 1;
  static const maxStreams = 8;

  static const _kTheme = 'ui.theme';
  static const _kName = 'device.name';
  static const _kSaveDir = 'transfer.saveDir';
  static const _kStreams = 'transfer.streams';
  static const _kTrusted = 'transfer.trusted';

  ThemeMode themeMode = ThemeMode.dark;

  /// The name the user typed, or null to use the platform's device name.
  String? deviceName;

  /// The folder the user picked, or null for Downloads/Hyperlane.
  String? saveDir;

  int streams = Hl.defaultStreams;

  /// Devices whose files are accepted without asking: device id to the name
  /// it had when trusted.
  Map<String, String> trusted = {};

  SharedPreferences? _prefs;

  Future<void> load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      themeMode = switch (prefs.getString(_kTheme)) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      };
      deviceName = _clean(prefs.getString(_kName));
      saveDir = _clean(prefs.getString(_kSaveDir));
      streams = (prefs.getInt(_kStreams) ?? Hl.defaultStreams).clamp(minStreams, maxStreams);
      trusted = _decodeTrusted(prefs.getString(_kTrusted));
    } catch (_) {
      // No storage (tests, or a broken prefs file): keep the defaults.
    }
    notifyListeners();
  }

  static Map<String, String> _decodeTrusted(String? raw) {
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return {};
      return {
        for (final e in m.entries)
          if (e.key is String && (e.key as String).isNotEmpty && e.value is String) e.key as String: e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  bool isTrusted(String deviceId) => deviceId.isNotEmpty && trusted.containsKey(deviceId);

  /// Accept files from [deviceId] without asking from now on.
  void trust(String deviceId, String name) {
    if (deviceId.isEmpty) return;
    trusted = {...trusted, deviceId: name};
    _prefs?.setString(_kTrusted, jsonEncode(trusted));
    notifyListeners();
  }

  void untrust(String deviceId) {
    trusted = {...trusted}..remove(deviceId);
    _prefs?.setString(_kTrusted, jsonEncode(trusted));
    notifyListeners();
  }

  static String? _clean(String? v) {
    final t = v?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  void setThemeMode(ThemeMode mode) {
    themeMode = mode;
    _prefs?.setString(_kTheme, mode.name);
    notifyListeners();
  }

  void setDeviceName(String? name) {
    var n = _clean(name);
    if (n != null && n.length > 48) n = n.substring(0, 48);
    deviceName = n;
    n == null ? _prefs?.remove(_kName) : _prefs?.setString(_kName, n);
    notifyListeners();
  }

  void setSaveDir(String? dir) {
    saveDir = _clean(dir);
    saveDir == null ? _prefs?.remove(_kSaveDir) : _prefs?.setString(_kSaveDir, saveDir!);
    notifyListeners();
  }

  void setStreams(int n) {
    streams = n.clamp(minStreams, maxStreams);
    _prefs?.setInt(_kStreams, streams);
    notifyListeners();
  }
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/protocol.dart';

/// A device paired with this one by comparing codes. Its id is tied to its
/// key, so nothing else can use it.
class PairedDevice {
  const PairedDevice({
    required this.name,
    required this.os,
    this.autoAccept = false,
    this.acceptRule = AcceptRule.ask,
    this.receiveFolder,
  });

  /// Its name when last seen.
  final String name;
  final String os;

  /// Its files arrive without asking.
  final bool autoAccept;

  /// What to do when this device sends files.
  final AcceptRule acceptRule;

  /// Override the default save folder for this device.
  final String? receiveFolder;

  PairedDevice copyWith({
    String? name,
    String? os,
    bool? autoAccept,
    AcceptRule? acceptRule,
    String? receiveFolder,
    bool clearReceiveFolder = false,
  }) => PairedDevice(
        name: name ?? this.name,
        os: os ?? this.os,
        autoAccept: autoAccept ?? this.autoAccept,
        acceptRule: acceptRule ?? this.acceptRule,
        receiveFolder: clearReceiveFolder ? null : (receiveFolder ?? this.receiveFolder),
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'os': os,
        'auto': autoAccept,
        'rule': acceptRule.name,
        if (receiveFolder != null) 'dir': receiveFolder,
      };

  static PairedDevice? fromJson(Object? v) {
    if (v is! Map || v['name'] is! String) return null;
    return PairedDevice(
      name: v['name'] as String,
      os: v['os'] is String ? v['os'] as String : 'DEV',
      autoAccept: v['auto'] == true,
      acceptRule: _ruleFromJson(v['rule']),
      receiveFolder: v['dir'] as String?,
    );
  }

  static AcceptRule _ruleFromJson(Object? v) {
    if (v is String) {
      return AcceptRule.values.byName(v);
    }
    return AcceptRule.ask;
  }
}

/// What to do when a paired device sends files.
enum AcceptRule {
  /// Always accept without asking.
  always,

  /// Accept only images and videos.
  mediaOnly,

  /// Always ask.
  ask,
}

/// User settings, saved on the device.
class SettingsStore extends ChangeNotifier {
  SettingsStore();

  static const minStreams = 1;
  static const maxStreams = 8;

  static const _kTheme = 'ui.theme';
  static const _kName = 'device.name';
  static const _kSaveDir = 'transfer.saveDir';
  static const _kStreams = 'transfer.streams';
  /// 1.0's "always accept" list, by ids that 1.1 no longer uses.
  static const _kTrusted = 'transfer.trusted';
  static const _kPaired = 'transfer.paired';

  ThemeMode themeMode = ThemeMode.dark;

  /// The name the user typed, or null to use the platform's device name.
  String? deviceName;

  /// The folder the user picked, or null for Downloads/Hyperlane.
  String? saveDir;

  int streams = Hl.defaultStreams;

  /// Paired devices, by id.
  Map<String, PairedDevice> paired = {};

  /// Names of devices trusted in 1.0. Their ids changed with 1.1's keys, so
  /// they must be paired again; Settings says so until dismissed.
  List<String> formerlyTrusted = const [];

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
      paired = _decodePaired(prefs.getString(_kPaired));
      formerlyTrusted = _decodeTrusted(prefs.getString(_kTrusted)).values.toList();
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

  static Map<String, PairedDevice> _decodePaired(String? raw) {
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return {};
      return {
        for (final e in m.entries)
          if (e.key is String && (e.key as String).isNotEmpty && PairedDevice.fromJson(e.value) != null)
            e.key as String: PairedDevice.fromJson(e.value)!,
      };
    } catch (_) {
      return {};
    }
  }

  void _savePaired() {
    _prefs?.setString(_kPaired, jsonEncode({for (final e in paired.entries) e.key: e.value.toJson()}));
    notifyListeners();
  }

  bool isPaired(String deviceId) => deviceId.isNotEmpty && paired.containsKey(deviceId);

  /// Files from [deviceId] arrive without asking: only for paired devices.
  bool isTrusted(String deviceId) => paired[deviceId]?.autoAccept ?? false;

  /// Remembers a device both users paired by comparing codes.
  void pair(String deviceId, String name, String os) {
    if (deviceId.isEmpty) return;
    final before = paired[deviceId];
    paired = {
      ...paired,
      deviceId: before?.copyWith(name: name, os: os) ?? PairedDevice(name: name, os: os),
    };
    _savePaired();
  }

  void unpair(String deviceId) {
    paired = {...paired}..remove(deviceId);
    _savePaired();
  }

  /// Accept files from a paired [deviceId] without asking, or ask again.
  void setAutoAccept(String deviceId, bool value) {
    final d = paired[deviceId];
    if (d == null || d.autoAccept == value) return;
    paired = {...paired, deviceId: d.copyWith(autoAccept: value)};
    _savePaired();
  }

  /// Sets the accept rule for a paired device.
  void setAcceptRule(String deviceId, AcceptRule rule) {
    final d = paired[deviceId];
    if (d == null || d.acceptRule == rule) return;
    paired = {...paired, deviceId: d.copyWith(acceptRule: rule)};
    _savePaired();
  }

  /// Sets a custom receive folder for a paired device.
  void setReceiveFolder(String deviceId, String? folder) {
    final d = paired[deviceId];
    if (d == null) return;
    paired = {...paired, deviceId: d.copyWith(receiveFolder: folder, clearReceiveFolder: folder == null)};
    _savePaired();
  }

  /// A paired device showed up under a new name.
  void renamePaired(String deviceId, String name) {
    final d = paired[deviceId];
    if (d == null || d.name == name) return;
    paired = {...paired, deviceId: d.copyWith(name: name)};
    _savePaired();
  }

  /// The note about 1.0's trusted devices was read.
  void dismissFormerlyTrusted() {
    formerlyTrusted = const [];
    _prefs?.remove(_kTrusted);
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

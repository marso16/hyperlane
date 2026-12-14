import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/errors.dart';
import '../core/protocol.dart';

/// What this device calls itself on the LAN.
class DeviceIdentity {
  const DeviceIdentity({required this.id, required this.name, required this.osCode});

  /// Random id, created once and kept, so other devices can tell us apart
  /// even when two share a name.
  final String id;

  /// Human-readable name shown on other devices' plates.
  final String name;

  /// Short OS tag drawn in a square badge: WIN, AND, LNX, MAC or IOS.
  final String osCode;

  PeerInfo get peer => PeerInfo(id: id, name: name, os: osCode);

  static const _idKey = 'device.id';
  static const _platform = MethodChannel('dev.hyperlane/platform');

  static String get _osCode => Platform.isWindows
      ? 'WIN'
      : Platform.isAndroid
          ? 'AND'
          : Platform.isLinux
              ? 'LNX'
              : Platform.isMacOS
                  ? 'MAC'
                  : Platform.isIOS
                      ? 'IOS'
                      : 'DEV';

  /// Quick, synchronous guess used before [load] finishes.
  factory DeviceIdentity.local() =>
      DeviceIdentity(id: '', name: _hostName() ?? _fallbackName, osCode: _osCode);

  /// Loads the saved id (creating one the first time) and the name: [chosen]
  /// if the user set one, else the best the platform offers (the phone's own
  /// name on Android, the PC name elsewhere).
  static Future<DeviceIdentity> load({String? chosen}) async {
    var id = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      id = prefs.getString(_idKey) ?? '';
      if (!isValidId(id)) {
        id = newId();
        await prefs.setString(_idKey, id);
      }
    } catch (_) {
      id = newId();
    }

    String? name = chosen;
    if (name == null && Platform.isAndroid) {
      try {
        name = await _platform.invokeMethod<String>('deviceName');
      } catch (_) {}
    }
    name ??= _hostName();
    name = (name == null || name.trim().isEmpty) ? _fallbackName : name.trim();
    if (name.length > 48) name = name.substring(0, 48);
    return DeviceIdentity(id: id, name: name, osCode: _osCode);
  }

  DeviceIdentity withName(String name) => DeviceIdentity(id: id, name: name, osCode: osCode);

  static String get _fallbackName =>
      Platform.isAndroid ? 'Android device' : 'This device';

  static String? _hostName() {
    try {
      final h = Platform.localHostname;
      return h.isEmpty || h == 'localhost' ? null : h;
    } catch (_) {
      return null;
    }
  }
}

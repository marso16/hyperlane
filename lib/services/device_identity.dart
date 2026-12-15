import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/crypto/device_key.dart';
import '../core/protocol.dart';

/// What this device calls itself on the LAN.
class DeviceIdentity {
  const DeviceIdentity({required this.id, required this.name, required this.osCode, this.key});

  /// The id of this device's [key], so other devices can tell us apart even
  /// when two share a name, and can check that it is really us.
  final String id;

  /// This device's key, made on first start and kept in the app's folder.
  /// Null only in the quick guess before [load] finishes.
  final DeviceKey? key;

  /// Human-readable name shown on other devices' plates.
  final String name;

  /// Short OS tag drawn in a square badge: WIN, AND, LNX, MAC or IOS.
  final String osCode;

  PeerInfo get peer => PeerInfo(id: id, name: name, os: osCode);

  static const _keyFile = 'device-key.json';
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

  /// Loads the saved key (making one the first time) and the name: [chosen]
  /// if the user set one, else the best the platform offers (the phone's own
  /// name on Android, the PC name elsewhere). [dir] overrides the app's
  /// support folder (tests).
  static Future<DeviceIdentity> load({String? chosen, String? dir, DeviceKey? key}) async {
    key ??= await _loadKey(dir);

    String? name = chosen;
    if (name == null && Platform.isAndroid) {
      try {
        name = await _platform.invokeMethod<String>('deviceName');
      } catch (_) {}
    }
    name ??= _hostName();
    name = (name == null || name.trim().isEmpty) ? _fallbackName : name.trim();
    if (name.length > 48) name = name.substring(0, 48);
    return DeviceIdentity(id: key.id, name: name, osCode: _osCode, key: key);
  }

  /// Reads the key file, or makes a new key and saves it. Without an app
  /// folder (some tests) the key lasts for this run only.
  static Future<DeviceKey> _loadKey(String? dir) async {
    File? file;
    try {
      dir ??= (await getApplicationSupportDirectory()).path;
      file = File(p.join(dir, _keyFile));
      if (await file.exists()) {
        final key = DeviceKey.fromJson(jsonDecode(await file.readAsString()));
        if (key != null) return key;
      }
    } catch (_) {
      // Unreadable: make a new one below.
    }
    final key = DeviceKey.generate();
    if (file != null) {
      try {
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(jsonEncode(key.toJson()), flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    }
    return key;
  }

  DeviceIdentity withName(String name) => DeviceIdentity(id: id, name: name, osCode: osCode, key: key);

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

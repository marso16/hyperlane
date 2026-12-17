import 'dart:async';

import 'package:flutter/services.dart';

/// Controls the local-only Wi-Fi hotspot on Android.
///
/// One device hosts a hotspot (no internet needed), shows its SSID and
/// password as a QR code, and the other device joins that network. Once both
/// are on it, normal LAN discovery takes over.
///
/// Hotspot creation runs through `dev.hyperlane/hotspot` on Android 10+;
/// everything else is a no-op.
class HotspotService {
  HotspotService();

  final MethodChannel _ch = const MethodChannel('dev.hyperlane/hotspot');

  /// Whether the device can open a local-only hotspot (Android 10+).
  Future<bool> get isAvailable async {
    try {
      return await _ch.invokeMethod('isAvailable') == true;
    } on PlatformException {
      return false;
    }
  }

  /// Opens a local-only hotspot and returns its [ssid] and [password].
  Future<({String ssid, String password})> start() async {
    final Map<dynamic, dynamic>? result;
    try {
      result = await _ch.invokeMethod<Map<dynamic, dynamic>>('startHotspot');
    } on PlatformException catch (e) {
      throw HotspotError(e.message ?? 'Could not start the hotspot.');
    }
    if (result == null) {
      throw const HotspotError('Could not start the hotspot.');
    }
    final ssid = result['ssid'] as String?;
    final password = result['password'] as String?;
    if (ssid == null || ssid.isEmpty) {
      throw const HotspotError('The hotspot did not report an SSID.');
    }
    return (ssid: ssid, password: password ?? '');
  }

  /// Closes the hotspot if one is open.
  Future<void> stop() async {
    try {
      await _ch.invokeMethod('stopHotspot');
    } on PlatformException {
      // Gone already: nothing to do.
    }
  }

  /// Asks Android to join [ssid] with [password]. On Android 10+ this opens the
  /// system dialog that lets the user confirm joining the network, and
  /// completes once the phone is on it. Throws [HotspotError] if it is not.
  Future<void> joinNetwork(String ssid, String password) async {
    try {
      await _ch.invokeMethod('joinNetwork', {'ssid': ssid, 'password': password});
    } on PlatformException catch (e) {
      throw HotspotError(e.message ?? 'Could not join $ssid.');
    }
  }
}

/// A hotspot could not be started (no Wi-Fi hardware, unsupported Android, or
/// another app already hosts one).
class HotspotError implements Exception {
  const HotspotError(this.message);
  final String message;
  @override
  String toString() => message;
}

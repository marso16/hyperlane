import 'dart:io';

/// What this device calls itself on the LAN.
///
/// M0 only reads values from the OS. Settings (M3) will let the user rename
/// the device and will persist the choice.
class DeviceIdentity {
  const DeviceIdentity({required this.name, required this.osCode});

  /// Human-readable name shown on other devices' plates.
  final String name;

  /// Short OS tag drawn in a square badge: WIN, AND, LNX, MAC or IOS.
  final String osCode;

  factory DeviceIdentity.local() {
    String host;
    try {
      host = Platform.localHostname;
    } catch (_) {
      host = '';
    }
    final code = Platform.isWindows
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
    // Android usually reports "localhost", which is useless as a name.
    final name = host.isEmpty || host == 'localhost'
        ? (Platform.isAndroid ? 'Android device' : 'This device')
        : host;
    return DeviceIdentity(name: name, osCode: code);
  }
}

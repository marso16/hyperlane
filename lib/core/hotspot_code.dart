import 'dart:io';

import 'protocol.dart';

/// What the hotspot host's QR code holds: the network to join
/// (`hyperlane://hotspot?s=<ssid>&p=<password>&a=<hostAddress>&P=<port>`).
///
/// Scanning it tells a device which Wi-Fi network to join and where the host
/// is on it, so both devices can then find each other with normal discovery.
class HotspotCode {
  const HotspotCode({
    required this.ssid,
    this.password = '',
    required this.host,
    this.port = Hl.transferPort,
  });

  /// Wi-Fi network name, as the hotspot reports it (with or without quotes).
  final String ssid;
  final String password;
  final InternetAddress host;
  final int port;

  String encode() => Uri(
        scheme: 'hyperlane',
        host: 'hotspot',
        queryParameters: {
          's': ssid,
          'p': password,
          'a': host.address,
          'P': '$port',
        },
      ).toString();

  /// Reads a scanned code. Returns null for anything that is not a valid
  /// Hyperlane hotspot code, so random QR codes are ignored.
  static HotspotCode? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'hyperlane' || uri.host != 'hotspot') return null;
    final ssid = uri.queryParameters['s'] ?? '';
    if (ssid.isEmpty) return null;
    final address = InternetAddress.tryParse(uri.queryParameters['a'] ?? '');
    if (address == null || address.type != InternetAddressType.IPv4) return null;
    final port = int.tryParse(uri.queryParameters['P'] ?? '');
    if (port == null || port < 1 || port > 65535) return null;
    return HotspotCode(
      ssid: ssid,
      password: uri.queryParameters['p'] ?? '',
      host: address,
      port: port,
    );
  }
}

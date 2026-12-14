import 'dart:io';

import 'protocol.dart';

/// What the Exit screen's QR code holds: every LAN address of the device and
/// its transfer port, as `hyperlane://connect?a=192.168.1.20,10.0.0.5&p=53318`.
///
/// Scanning it does what "Connect by IP" does, trying each address in turn,
/// so it also works when the phone shares only one of the PC's networks.
class ConnectCode {
  const ConnectCode({required this.addresses, this.port = Hl.transferPort});

  /// IPv4 addresses, best first.
  final List<String> addresses;
  final int port;

  static const _maxAddresses = 4;

  String encode() => Uri(
        scheme: 'hyperlane',
        host: 'connect',
        queryParameters: {
          'a': addresses.take(_maxAddresses).join(','),
          'p': '$port',
        },
      ).toString();

  /// Reads a scanned code. Returns null for anything that is not a valid
  /// Hyperlane code, so random QR codes are ignored.
  static ConnectCode? parse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'hyperlane' || uri.host != 'connect') return null;
    final port = int.tryParse(uri.queryParameters['p'] ?? '');
    if (port == null || port < 1 || port > 65535) return null;
    final addresses = [
      for (final a in (uri.queryParameters['a'] ?? '').split(','))
        if (InternetAddress.tryParse(a.trim())?.type == InternetAddressType.IPv4) a.trim(),
    ];
    if (addresses.isEmpty) return null;
    return ConnectCode(addresses: addresses.take(_maxAddresses).toList(), port: port);
  }
}

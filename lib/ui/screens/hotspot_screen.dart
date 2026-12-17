import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/hotspot_code.dart';
import '../../services/hotspot_service.dart';
import '../../services/lan_service.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/qr_plate.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';

/// Opens the hotspot screen over the current one.
Future<void> openHotspotScreen(BuildContext context, {
  required HotspotService hotspot,
  required LanService lan,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => HotspotScreen(hotspot: hotspot, lan: lan)),
  );
}

/// Hosts a local-only Wi-Fi hotspot (no internet needed) and shows how to
/// join it.
///
/// The other device scans the QR code (or types the SSID and password into
/// its Wi-Fi settings), joins the same network, and then normal LAN discovery
/// finds both devices.
class HotspotScreen extends StatefulWidget {
  const HotspotScreen({super.key, required this.hotspot, required this.lan});

  final HotspotService hotspot;
  final LanService lan;

  @override
  State<HotspotScreen> createState() => _HotspotScreenState();
}

class _HotspotScreenState extends State<HotspotScreen> {
  bool _busy = false;
  bool _hosting = false;
  String? _ssid;
  String? _password;
  InternetAddress? _host;
  String? _error;

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final info = await widget.hotspot.start();
      final host = await _gatewayAddress();
      if (!mounted) return;
      setState(() {
        _hosting = true;
        _ssid = info.ssid;
        _password = info.password;
        _host = host;
        _busy = false;
      });
    } on HotspotError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not start the hotspot: $e';
      });
    }
  }

  Future<void> _stop() async {
    await widget.hotspot.stop();
    if (!mounted) return;
    setState(() {
      _hosting = false;
      _ssid = null;
      _password = null;
      _host = null;
    });
  }

  /// The hotspot's own address on the network it creates, e.g. 192.168.43.1.
  Future<InternetAddress?> _gatewayAddress() async {
    final addrs = widget.lan.addresses.firstWhere(
      (a) => a.type == InternetAddressType.IPv4 && a.address.startsWith('192.168.'),
      orElse: () => widget.lan.addresses.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => InternetAddress.anyIPv4,
      ),
    );
    return addrs;
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return ScreenFrame(
      title: 'Off the grid',
      caption: 'No router needed. Host a network the other device joins.',
      children: [
        if (_busy) ...[
          const SizedBox(height: 16),
          Container(
            color: p.surface,
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LaneTrack(lanes: 2, speed: 0.8),
                const SizedBox(height: 14),
                Text('Starting the hotspot...', style: TextStyle(color: p.muted, fontSize: 14)),
              ],
            ),
          ),
          const SizedBox(height: 32),
        ],
        if (_hosting) ...[
          const SectionMarker('Join this network'),
          const SizedBox(height: 12),
          _HotspotRow(label: 'Network', value: _ssid ?? ''),
          const SizedBox(height: 8),
          _HotspotRow(label: 'Password', value: _password ?? '', reveal: true),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: QrPlate(
              data: HotspotCode(
                ssid: _ssid ?? '',
                password: _password ?? '',
                host: _host ?? InternetAddress.anyIPv4,
                port: widget.lan.port,
              ).encode(),
              size: 168,
              label: 'QR code of the hotspot network',
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'On the other device, open Wi-Fi settings and join this network, '
            'or scan this code. Once both devices are on it, they appear in '
            'Around you as usual. All transfers stay encrypted.',
            style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 28),
          SignPlate(
            onPressed: _busy ? null : _stop,
            child: const Row(
              children: [
                Expanded(child: Text('Stop the hotspot')),
                GlyphIcon(Glyph.cross, size: 20),
              ],
            ),
          ),
        ] else ...[
          if (_error != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.base,
                border: Border(left: BorderSide(color: p.error, width: 4)),
              ),
              child: Text(_error!, style: TextStyle(color: p.text, fontSize: 14, height: 1.4)),
            ),
            const SizedBox(height: 20),
          ],
          SignPlate(
            onPressed: _busy ? null : _create,
            child: const Row(
              children: [
                Expanded(child: Text('Make the hotspot')),
                GlyphIcon(Glyph.plus, size: 20),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// One line of hotspot credentials: label on the left, value on the right.
class _HotspotRow extends StatelessWidget {
  const _HotspotRow({required this.label, required this.value, this.reveal = false});

  final String label;
  final String value;
  final bool reveal;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      color: p.surface,
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: HlText.marker.copyWith(color: p.muted)),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: HlText.mono.copyWith(color: p.text, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }
}

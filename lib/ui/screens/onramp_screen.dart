import 'package:material_ui/material_ui.dart';

import '../../services/lan_service.dart';
import '../widgets/glyphs.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/connect_dialog.dart';
import '../widgets/device_plate.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';

/// On-ramp: choose files, then choose a nearby device to send them to.
///
/// M2: nearby devices and Connect by IP are live. Picking files and sending
/// arrive in M3.
class OnRampScreen extends StatelessWidget {
  const OnRampScreen({super.key, required this.lan});

  final LanService lan;

  void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _connect(BuildContext context) async {
    final device = await showConnectDialog(context, lan);
    if (device != null && context.mounted) {
      _say(context, 'Connected to ${device.info.name}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return ListenableBuilder(
      listenable: lan,
      builder: (context, _) => ScreenFrame(
        title: 'On-ramp',
        caption: 'Load files, pick a device, go.',
        children: [
          SignPlate(
            semanticLabel: 'Select files',
            onPressed: () => _say(context, 'Picking files arrives in the next version.'),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
            chamfer: 16,
            child: const Row(
              children: [
                Expanded(child: Text('SELECT FILES', style: TextStyle(fontSize: 22))),
                GlyphIcon(Glyph.arrow, size: 26),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SignPlate(
                  style: PlateStyle.outline,
                  onPressed: () => _say(context, 'Folder picking arrives in the next version.'),
                  child: const Text('FOLDER'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SignPlate(
                  style: PlateStyle.outline,
                  onPressed: () => _say(context, 'Text sharing arrives in a later version.'),
                  child: const Text('TEXT'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          SectionMarker(
            'Loaded',
            trailing: Text('0 FILES · 0 B', style: HlText.mono.copyWith(color: p.muted)),
          ),
          const SizedBox(height: 12),
          const LaneEmptyState(message: 'Nothing on the ramp yet.', lanes: 1),
          const SizedBox(height: 32),
          SectionMarker(
            'Nearby',
            trailing: Text(
              lan.devices.isEmpty ? 'SCANNING' : '${lan.devices.length} FOUND',
              style: HlText.mono.copyWith(color: p.muted),
            ),
          ),
          const SizedBox(height: 12),
          if (lan.status == LanStatus.failed)
            _Warning(text: lan.error ?? 'The network is unavailable.')
          else if (lan.devices.isEmpty)
            Container(
              color: p.surface,
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LaneTrack(lanes: 3, speed: 0.35),
                  const SizedBox(height: 16),
                  Text(
                    'Looking for Hyperlane on this network. Open it on the other '
                    'device, on the same Wi-Fi or LAN.',
                    style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
                  ),
                ],
              ),
            )
          else
            for (final d in lan.devices) ...[
              DevicePlate(
                device: d,
                onTap: () => _say(context, 'Sending to ${d.info.name} arrives in the next version.'),
              ),
              const SizedBox(height: 8),
            ],
          const SizedBox(height: 10),
          SignPlate(
            style: PlateStyle.outline,
            onPressed: () => _connect(context),
            child: const Row(
              children: [
                Expanded(child: Text('CONNECT BY IP')),
                GlyphIcon(Glyph.plus, size: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: p.error, width: 4)),
      ),
      child: Text(text, style: TextStyle(color: p.text, fontSize: 14, height: 1.4)),
    );
  }
}

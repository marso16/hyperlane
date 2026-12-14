import 'package:material_ui/material_ui.dart';

import '../../core/discovery.dart';
import 'glyphs.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'markers.dart';
import 'sign_plate.dart';

/// A nearby device, drawn as a road-sign plate: square OS tag, the device
/// name in condensed caps, and its address underneath.
class DevicePlate extends StatelessWidget {
  const DevicePlate({super.key, required this.device, required this.onTap});

  final DiscoveredDevice device;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return SignPlate(
      style: PlateStyle.panel,
      chamfer: 10,
      onPressed: onTap,
      semanticLabel: 'Send to ${device.info.name}',
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          CodeTag(device.info.os, size: 40),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  device.info.name.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HlText.plate.copyWith(fontSize: 19, color: p.text),
                ),
                const SizedBox(height: 3),
                Text(
                  '${device.address.address}:${device.port}',
                  style: HlText.mono.copyWith(fontSize: 12, color: p.muted),
                ),
              ],
            ),
          ),
          if (device.manual) ...[
            const CodeTag('IP', size: 26),
            const SizedBox(width: 12),
          ],
          GlyphIcon(Glyph.arrow, size: 22, color: p.accent),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../core/discovery.dart';
import 'glyphs.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'markers.dart';
import 'sign_plate.dart';

/// A nearby device, drawn as a road-sign plate: square OS tag, the device
/// name in condensed caps, and its address underneath. A paired device
/// carries a PAIRED tag; an unpaired one gets a PAIR plate beside it.
class DevicePlate extends StatelessWidget {
  const DevicePlate({super.key, required this.device, required this.onTap, this.paired = false, this.onPair});

  final DiscoveredDevice device;
  final VoidCallback onTap;
  final bool paired;

  /// Starts pairing; null hides the PAIR plate.
  final VoidCallback? onPair;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final plate = SignPlate(
      style: PlateStyle.panel,
      chamfer: 10,
      onPressed: onTap,
      semanticLabel: device.outdated
          ? '${device.info.name}, runs an older Hyperlane'
          : 'Send to ${device.info.name}${paired ? ', paired' : ''}',
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          CodeTag(device.info.os, size: 40),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        device.info.name.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HlText.plate.copyWith(fontSize: 19, color: device.outdated ? p.muted : p.text),
                      ),
                    ),
                    if (paired) ...[const SizedBox(width: 8), const LabelTag('PAIRED', filled: true)],
                    if (device.outdated) ...[const SizedBox(width: 8), const LabelTag('UPDATE IT')],
                  ],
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
          GlyphIcon(Glyph.arrow, size: 22, color: device.outdated ? p.line : p.accent),
        ],
      ),
    );
    if (onPair == null) return plate;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: plate),
          const SizedBox(width: 8),
          SignPlate(
            style: PlateStyle.outline,
            chamfer: 10,
            onPressed: onPair,
            semanticLabel: 'Pair with ${device.info.name}',
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: const Center(child: Text('PAIR')),
          ),
        ],
      ),
    );
  }
}

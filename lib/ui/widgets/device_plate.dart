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
  const DevicePlate({
    super.key,
    required this.device,
    required this.onTap,
    this.paired = false,
    this.onPair,
    this.selected = false,
    this.onSelect,
    this.selectionMode = false,
  });

  final DiscoveredDevice device;
  final VoidCallback onTap;
  final bool paired;

  /// Starts pairing; null hides the PAIR plate.
  final VoidCallback? onPair;

  /// Whether this device is selected for multi-send.
  final bool selected;

  /// Called when the selection checkbox is toggled.
  final VoidCallback? onSelect;

  /// When true, show a selection checkbox instead of the arrow.
  final bool selectionMode;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final plate = SignPlate(
      style: PlateStyle.panel,
      chamfer: 10,
      onPressed: selectionMode ? onSelect : onTap,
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
          if (selectionMode)
            _SelectionBox(checked: selected)
          else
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

class _SelectionBox extends StatelessWidget {
  const _SelectionBox({required this.checked});
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: checked ? p.accent : p.line, width: 2),
        borderRadius: const BorderRadius.all(Radius.circular(2)),
        color: checked ? p.accent.withValues(alpha: 0.15) : Colors.transparent,
      ),
      child: checked
          ? GlyphIcon(Glyph.check, size: 16, color: p.accent)
          : null,
    );
  }
}

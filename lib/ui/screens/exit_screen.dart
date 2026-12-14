import 'package:material_ui/material_ui.dart';

import '../../services/device_identity.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';

/// Exit: where incoming transfers leave the lane. Shows how other devices
/// can find this one.
class ExitScreen extends StatelessWidget {
  const ExitScreen({super.key, required this.identity});

  final DeviceIdentity identity;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return ScreenFrame(
      title: 'Exit',
      caption: 'Incoming files leave the lane here.',
      children: [
        SignPlate(
          style: PlateStyle.panel,
          chamfer: 18,
          padding: const EdgeInsets.all(22),
          child: Row(
            children: [
              CodeTag(identity.osCode, inverted: true, size: 52),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('VISIBLE AS',
                        style: HlText.marker.copyWith(color: p.muted)),
                    const SizedBox(height: 4),
                    Text(
                      identity.name,
                      style: HlText.sign.copyWith(fontSize: 30, color: p.text),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        const SectionMarker('Direct address'),
        const SizedBox(height: 12),
        _AddressRow(label: 'IP', value: 'pending'),
        _AddressRow(label: 'PORT', value: '53318'),
        const SizedBox(height: 28),
        const SectionMarker('Incoming'),
        const SizedBox(height: 12),
        const LaneEmptyState(message: 'No offers waiting.'),
      ],
    );
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      color: p.surface,
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(label, style: HlText.marker.copyWith(color: p.muted)),
          ),
          Text(value, style: HlText.mono.copyWith(color: p.text, fontSize: 15)),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../services/lan_service.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';

/// Exit: where incoming transfers leave the lane. Shows how other devices
/// can find this one.
class ExitScreen extends StatelessWidget {
  const ExitScreen({super.key, required this.lan});

  final LanService lan;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lan,
      builder: (context, _) {
        final p = HlPalette.of(context);
        final id = lan.identity;
        final (statusColor, statusText) = switch (lan.status) {
          LanStatus.online => (p.success, 'VISIBLE ON THIS NETWORK'),
          LanStatus.starting => (p.accent, 'STARTING'),
          LanStatus.failed => (p.error, 'NOT VISIBLE'),
        };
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
                  CodeTag(id.osCode, inverted: true, size: 52),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('VISIBLE AS', style: HlText.marker.copyWith(color: p.muted)),
                        const SizedBox(height: 4),
                        Text(
                          id.name,
                          style: HlText.sign.copyWith(fontSize: 30, color: p.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Container(width: 10, height: 10, color: statusColor),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                statusText,
                                style: HlText.marker.copyWith(color: p.text, letterSpacing: 1.5),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (lan.status == LanStatus.failed && lan.error != null) ...[
              const SizedBox(height: 10),
              Text(lan.error!, style: TextStyle(color: p.error, fontSize: 14)),
            ],
            const SizedBox(height: 28),
            const SectionMarker('Direct address'),
            const SizedBox(height: 12),
            if (lan.addresses.isEmpty)
              const _AddressRow(label: 'IP', value: 'no network')
            else
              for (final a in lan.addresses)
                _AddressRow(label: 'IP', value: a.address, selectable: true),
            _AddressRow(label: 'PORT', value: '${lan.port}'),
            const SizedBox(height: 8),
            Text(
              'On a network where devices do not appear by themselves, type this '
              'address into Connect by IP on the other device.',
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 28),
            const SectionMarker('Incoming'),
            const SizedBox(height: 12),
            const LaneEmptyState(message: 'Receiving files arrives in the next version.'),
          ],
        );
      },
    );
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.label, required this.value, this.selectable = false});

  final String label;
  final String value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final style = HlText.mono.copyWith(color: p.text, fontSize: 15);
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
          Expanded(
            child: selectable ? SelectableText(value, style: style) : Text(value, style: style),
          ),
        ],
      ),
    );
  }
}

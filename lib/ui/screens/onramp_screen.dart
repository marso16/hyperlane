import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';

/// On-ramp: choose files, then choose a nearby device to send them to.
///
/// M0 shell: the layout and design are final, the actions arrive in M3.
class OnRampScreen extends StatelessWidget {
  const OnRampScreen({super.key});

  void _comingSoon(BuildContext context, String what) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$what arrives in a later build.')));
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return ScreenFrame(
      title: 'On-ramp',
      caption: 'Load files, pick a device, go.',
      children: [
        SignPlate(
          semanticLabel: 'Select files',
          onPressed: () => _comingSoon(context, 'File picking'),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
          chamfer: 16,
          child: const Row(
            children: [
              Expanded(child: Text('SELECT FILES', style: TextStyle(fontSize: 22))),
              Text('→', style: TextStyle(fontSize: 26)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: SignPlate(
                style: PlateStyle.outline,
                onPressed: () => _comingSoon(context, 'Folder picking'),
                child: const Text('FOLDER'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SignPlate(
                style: PlateStyle.outline,
                onPressed: () => _comingSoon(context, 'Text sharing'),
                child: const Text('TEXT'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        SectionMarker(
          'Loaded',
          trailing: Text('0 FILES · 0 B',
              style: HlText.mono.copyWith(color: p.muted)),
        ),
        const SizedBox(height: 12),
        const LaneEmptyState(message: 'Nothing on the ramp yet.', lanes: 1),
        const SizedBox(height: 32),
        const SectionMarker('Nearby'),
        const SizedBox(height: 12),
        Container(
          color: p.surface,
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const LaneTrack(lanes: 3, speed: 0.35),
              const SizedBox(height: 16),
              Text('Scanning the network for Hyperlane devices…',
                  style: TextStyle(color: p.muted, fontSize: 14)),
            ],
          ),
        ),
      ],
    );
  }
}

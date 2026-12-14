import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';
import 'lane_marking.dart';

/// Common layout for every main screen: a sign-lettered title, a one-line
/// caption, a lane marking, then the screen body.
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({
    super.key,
    required this.title,
    required this.caption,
    required this.children,
  });

  final String title;
  final String caption;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
            children: [
              Text(title.toUpperCase(), style: HlText.sign.copyWith(color: p.text)),
              const SizedBox(height: 6),
              Text(caption, style: TextStyle(color: p.muted, fontSize: 15)),
              const SizedBox(height: 18),
              const LaneDivider(),
              const SizedBox(height: 24),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// A quiet empty-state block: lanes scrolling slowly above a short message.
class LaneEmptyState extends StatelessWidget {
  const LaneEmptyState({super.key, required this.message, this.lanes = 2});

  final String message;
  final int lanes;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
      color: p.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LaneTrack(lanes: lanes, color: p.line, speed: 0.2),
          const SizedBox(height: 16),
          Text(message, style: TextStyle(color: p.muted, fontSize: 14)),
        ],
      ),
    );
  }
}

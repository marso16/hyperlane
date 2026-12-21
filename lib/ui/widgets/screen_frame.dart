import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';
import 'lane_marking.dart';

/// Common layout for every main screen: a large title in sentence case, a
/// one-line caption on the right (or under it on a phone), a rule, then the
/// screen body.
class ScreenFrame extends StatelessWidget {
  const ScreenFrame({
    super.key,
    required this.title,
    required this.caption,
    required this.children,
    this.leading,
  });

  final String title;
  final String caption;
  final List<Widget> children;

  /// Shown above the title, such as a way back.
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final titleText = Text(title, style: HlText.display(wide ? 40 : 34).copyWith(color: p.text));
    final captionText = Text(caption, style: TextStyle(color: p.muted, fontSize: 14, height: 1.35));
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: EdgeInsets.fromLTRB(wide ? 48 : 20, wide ? 36 : 26, wide ? 48 : 20, 32),
            children: [
              if (leading != null) ...[leading!, const SizedBox(height: 10)],
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: titleText),
                    const SizedBox(width: 24),
                    Flexible(child: Padding(padding: const EdgeInsets.only(bottom: 4), child: captionText)),
                  ],
                )
              else ...[
                titleText,
                const SizedBox(height: 8),
                captionText,
              ],
              const SizedBox(height: 18),
              const LaneDivider(),
              const SizedBox(height: 28),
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
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LaneTrack(lanes: lanes, color: p.muted.withValues(alpha: 0.5), speed: 0.2),
          const SizedBox(height: 16),
          Text(message, style: TextStyle(color: p.muted, fontSize: 14, height: 1.4)),
        ],
      ),
    );
  }
}

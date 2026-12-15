import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';

/// A small condensed-caps section header with a short amber bar in front,
/// like the stub of a lane marking.
class SectionMarker extends StatelessWidget {
  const SectionMarker(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Row(
      children: [
        Container(width: 14, height: 3, color: p.accent),
        const SizedBox(width: 10),
        Text(label.toUpperCase(), style: HlText.marker.copyWith(color: p.muted)),
        const Spacer(),
        ?trailing,
      ],
    );
  }
}

/// A square badge with a short code, like an exit number on a sign.
///
/// Used for OS tags (WIN, AND) and tab numbers. Deliberately square: the app
/// avoids circular badges and avatars.
class CodeTag extends StatelessWidget {
  const CodeTag(this.code, {super.key, this.inverted = false, this.size = 34});

  final String code;
  final bool inverted;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: inverted ? p.accent : Colors.transparent,
        border: Border.all(color: inverted ? p.accent : p.line, width: 1.5),
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
      child: Text(
        code,
        style: HlText.marker.copyWith(
          fontSize: size * 0.34,
          letterSpacing: 0.8,
          color: inverted ? p.onAccent : p.text,
        ),
      ),
    );
  }
}

/// A short word on a small plate, like the supplementary plate under a road
/// sign: `PAIRED`, `1.0`.
class LabelTag extends StatelessWidget {
  const LabelTag(this.label, {super.key, this.filled = false});

  final String label;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: filled ? p.accent : Colors.transparent,
        border: Border.all(color: filled ? p.accent : p.line, width: 1.5),
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
      child: Text(
        label,
        style: HlText.marker.copyWith(fontSize: 10.5, letterSpacing: 1, color: filled ? p.onAccent : p.muted),
      ),
    );
  }
}

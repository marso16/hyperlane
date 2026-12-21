import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';
import 'pressable.dart';

/// A section name in small type, with an optional value on the right and a
/// one-pixel rule underneath, like the heading of a printed table.
class SectionMarker extends StatelessWidget {
  const SectionMarker(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Text(label, style: HlText.marker.copyWith(color: p.muted, fontSize: 14)),
            ),
            if (trailing != null)
              DefaultTextStyle.merge(
                style: TextStyle(color: p.muted),
                child: trailing!,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: p.rule),
      ],
    );
  }
}

/// A short code in small monospace: OS tags (WIN, AND) and row numbers.
///
/// [inverted] marks the active one in the accent colour. [size] is the width
/// it takes, so codes line up in a column.
class CodeTag extends StatelessWidget {
  const CodeTag(this.code, {super.key, this.inverted = false, this.size = 34});

  final String code;
  final bool inverted;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return SizedBox(
      width: size,
      child: Text(
        code,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: HlText.mono.copyWith(
          fontSize: 11,
          color: inverted ? p.accent : p.muted,
          fontWeight: inverted ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    );
  }
}

/// A word that qualifies a name: `Paired`, `Update it`. [filled] marks a
/// positive state in the accent colour.
class LabelTag extends StatelessWidget {
  const LabelTag(this.label, {super.key, this.filled = false});

  final String label;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Text(
      label,
      style: HlText.marker.copyWith(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: filled ? p.accent : p.muted,
      ),
    );
  }
}

/// One line of a printed table: a muted label on the left, the value after
/// it, and a hairline underneath.
class RuleRow extends StatelessWidget {
  const RuleRow({super.key, required this.label, required this.child, this.labelWidth = 96});

  final String label;
  final Widget child;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 46),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Row(
        children: [
          SizedBox(width: labelWidth, child: Text(label, style: TextStyle(color: p.muted, fontSize: 14))),
          Expanded(
            child: DefaultTextStyle.merge(
              style: TextStyle(color: p.text, fontSize: 15),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// A full-width action written as words on a hairline row, with an optional
/// hint or arrow on the right. It nudges right and turns blue on hover.
class ActionLine extends StatefulWidget {
  const ActionLine({
    super.key,
    required this.label,
    required this.onTap,
    this.detail,
    this.trailing,
    this.accent = false,
    this.autofocus = false,
  });

  final String label;

  /// Take the keyboard focus when shown.
  final bool autofocus;

  /// A quieter line under the label.
  final String? detail;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// Draws the label in the accent colour, for the main action in a list.
  final bool accent;

  @override
  State<ActionLine> createState() => _ActionLineState();
}

class _ActionLineState extends State<ActionLine> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final enabled = widget.onTap != null;
    final color = !enabled ? p.muted : (_hover || widget.accent ? p.accent : p.text);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          autofocus: widget.autofocus,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            constraints: const BoxConstraints(minHeight: 52),
            padding: EdgeInsets.fromLTRB(_hover && enabled ? 8 : 0, 12, 0, 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.label, style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.w600)),
                      if (widget.detail != null) ...[
                        const SizedBox(height: 3),
                        Text(widget.detail!, style: TextStyle(color: p.muted, fontSize: 13, height: 1.35)),
                      ],
                    ],
                  ),
                ),
                if (widget.trailing != null) ...[const SizedBox(width: 12), widget.trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

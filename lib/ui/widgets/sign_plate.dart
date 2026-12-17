import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme.dart';

/// How a [SignPlate] is painted.
enum PlateStyle {
  /// Solid ultramarine: the one primary action on a screen.
  primary,

  /// A one-pixel ink outline: secondary actions.
  outline,

  /// A flat surface panel: informational blocks and list rows.
  panel,
}

/// Hyperlane's button and block: a plain rectangle with square corners.
///
/// It replaces stock buttons and cards. [chamfer] is kept for older callers
/// and no longer changes the shape.
class SignPlate extends StatefulWidget {
  const SignPlate({
    super.key,
    required this.child,
    this.onPressed,
    this.style = PlateStyle.primary,
    this.chamfer = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final PlateStyle style;
  final double chamfer;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;

  @override
  State<SignPlate> createState() => _SignPlateState();
}

class _SignPlateState extends State<SignPlate> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final enabled = widget.onPressed != null;

    final (Color fill, Color fg, Color? edge) = switch (widget.style) {
      PlateStyle.primary => (p.accent, p.onAccent, null),
      PlateStyle.outline => (
          _hover ? p.raised : Colors.transparent,
          p.text,
          enabled ? p.rule : p.line,
        ),
      PlateStyle.panel => (_hover && enabled ? p.raised : p.surface, p.text, null),
    };

    final shape = RoundedRectangleBorder(
      side: edge == null ? BorderSide.none : BorderSide(color: edge),
    );
    final hoverFill = widget.style == PlateStyle.primary && _hover && enabled
        ? Color.alphaBlend(p.text.withValues(alpha: 0.12), fill)
        : fill;

    Widget plate = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      transform: Matrix4.translationValues(0, _down ? 1 : 0, 0),
      decoration: ShapeDecoration(
        color: enabled || widget.style != PlateStyle.primary
            ? hoverFill
            : p.raised,
        shape: shape,
      ),
      padding: widget.padding,
      child: DefaultTextStyle.merge(
        style: HlText.plate.copyWith(color: enabled ? fg : p.muted),
        child: IconTheme.merge(
          data: IconThemeData(color: enabled ? fg : p.muted, size: 20),
          child: widget.child,
        ),
      ),
    );

    if (!enabled) return plate;

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: widget.onPressed,
          child: plate,
        ),
      ),
    );
  }
}

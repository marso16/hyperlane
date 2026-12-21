import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// Anything that can be pressed: by touch, by mouse, and by keyboard or a
/// TV remote (arrows move to it, Enter, Space or OK press it).
///
/// While it has the keyboard focus, and only when the user is moving with
/// keys (never on touch), a 2 px mark is drawn around it.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.onTapDown,
    this.onTapUp,
    this.onTapCancel,
    this.autofocus = false,
    this.focusNode,
    this.markColor,
    this.markInset = 0,
    this.cursor = true,
    this.onFocusMark,
  });

  final VoidCallback? onTap;
  final Widget child;
  final VoidCallback? onLongPress;
  final GestureTapDownCallback? onTapDown;
  final GestureTapUpCallback? onTapUp;
  final VoidCallback? onTapCancel;
  final bool autofocus;
  final FocusNode? focusNode;

  /// The focus mark's colour. Defaults to the accent; pass another on
  /// surfaces that are already the accent.
  final Color? markColor;

  /// How far inside the edges the mark is drawn (negative: outside).
  final double markInset;

  /// Show the click cursor on hover.
  final bool cursor;

  /// Told when the focus mark appears or goes, for widgets that also change
  /// their own look on focus.
  final ValueChanged<bool>? onFocusMark;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _focused = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  @override
  Widget build(BuildContext context) {
    final color = widget.markColor ?? HlPalette.of(context).accent;
    return FocusableActionDetector(
      enabled: _enabled,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      mouseCursor: _enabled && widget.cursor ? SystemMouseCursors.click : MouseCursor.defer,
      onShowFocusHighlight: (v) {
        if (v == _focused) return;
        setState(() => _focused = v);
        widget.onFocusMark?.call(v);
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          (widget.onTap ?? widget.onLongPress)?.call();
          return null;
        }),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onTapDown: widget.onTapDown,
        onTapUp: widget.onTapUp,
        onTapCancel: widget.onTapCancel,
        child: CustomPaint(
          foregroundPainter: _focused ? _FocusMark(color, widget.markInset) : null,
          child: widget.child,
        ),
      ),
    );
  }
}

class _FocusMark extends CustomPainter {
  _FocusMark(this.color, this.inset);

  final Color color;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (Offset.zero & size).deflate(inset + 1);
    canvas.drawRect(
      r,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_FocusMark old) => old.color != color || old.inset != inset;
}

import 'package:material_ui/material_ui.dart';

/// Hyperlane's own line glyphs, drawn in code with square ends so they match
/// the sign lettering and never depend on a font having the character.
enum Glyph { arrow, back, plus, minus, cross, check }

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(this.glyph, {super.key, this.size = 20, this.color});

  final Glyph glyph;
  final double size;

  /// Defaults to the surrounding icon color (set by SignPlate).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? DefaultTextStyle.of(context).style.color!;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _GlyphPainter(glyph, c)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.12
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    switch (glyph) {
      case Glyph.arrow:
        canvas.drawLine(Offset(w * 0.12, w * 0.5), Offset(w * 0.84, w * 0.5), paint);
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.56, w * 0.24)
            ..lineTo(w * 0.84, w * 0.5)
            ..lineTo(w * 0.56, w * 0.76),
          paint,
        );
      case Glyph.back:
        canvas.drawLine(Offset(w * 0.88, w * 0.5), Offset(w * 0.16, w * 0.5), paint);
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.44, w * 0.24)
            ..lineTo(w * 0.16, w * 0.5)
            ..lineTo(w * 0.44, w * 0.76),
          paint,
        );
      case Glyph.plus:
        canvas.drawLine(Offset(w * 0.5, w * 0.18), Offset(w * 0.5, w * 0.82), paint);
        canvas.drawLine(Offset(w * 0.18, w * 0.5), Offset(w * 0.82, w * 0.5), paint);
      case Glyph.minus:
        canvas.drawLine(Offset(w * 0.18, w * 0.5), Offset(w * 0.82, w * 0.5), paint);
      case Glyph.cross:
        canvas.drawLine(Offset(w * 0.24, w * 0.24), Offset(w * 0.76, w * 0.76), paint);
        canvas.drawLine(Offset(w * 0.76, w * 0.24), Offset(w * 0.24, w * 0.76), paint);
      case Glyph.check:
        canvas.drawPath(
          Path()
            ..moveTo(w * 0.2, w * 0.5)
            ..lineTo(w * 0.45, w * 0.75)
            ..lineTo(w * 0.8, w * 0.2),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

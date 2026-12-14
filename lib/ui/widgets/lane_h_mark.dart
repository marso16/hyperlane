import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

/// The Hyperlane logo ("Lane H") drawn in code, so it stays crisp at any size
/// without an SVG package. Same geometry as assets/brand/hyperlane-logo.svg.
class LaneHMark extends StatelessWidget {
  const LaneHMark({super.key, this.size = 28, this.plate = true});

  final double size;

  /// Draw the cut-corner asphalt plate behind the mark.
  final bool plate;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _LaneHPainter(
          plate: plate ? const Color(0xFF16181B) : null,
          amber: p.accent,
        ),
      ),
    );
  }
}

class _LaneHPainter extends CustomPainter {
  const _LaneHPainter({required this.plate, required this.amber});

  final Color? plate;
  final Color amber;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 1024;
    Offset pt(double x, double y) => Offset(x * k, y * k);
    Path poly(List<double> xy) {
      final path = Path()..moveTo(xy[0] * k, xy[1] * k);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i] * k, xy[i + 1] * k);
      }
      return path..close();
    }

    if (plate != null) {
      canvas.drawPath(
        poly([0, 0, 864, 0, 1024, 160, 1024, 1024, 160, 1024, 0, 864]),
        Paint()..color = plate!,
      );
    }
    final solid = Paint()..color = amber;
    canvas.drawRect(Rect.fromPoints(pt(236, 236), pt(364, 788)), solid);
    canvas.drawRect(Rect.fromPoints(pt(660, 236), pt(788, 788)), solid);
    const dashes = [
      (0.4, [416.0, 442.0, 470.0, 442.0, 434.0, 582.0, 380.0, 582.0]),
      (0.7, [504.0, 442.0, 558.0, 442.0, 522.0, 582.0, 468.0, 582.0]),
      (1.0, [592.0, 442.0, 646.0, 442.0, 610.0, 582.0, 556.0, 582.0]),
    ];
    for (final (alpha, xy) in dashes) {
      canvas.drawPath(poly(xy), Paint()..color = amber.withValues(alpha: alpha));
    }
  }

  @override
  bool shouldRepaint(_LaneHPainter old) => old.plate != plate || old.amber != amber;
}

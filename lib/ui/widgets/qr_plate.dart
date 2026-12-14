import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../theme/palette.dart';

/// A QR code on a light sign plate, drawn with square modules.
///
/// Always dark on light, in both themes: many scanners cannot read an
/// inverted code.
class QrPlate extends StatelessWidget {
  const QrPlate({
    super.key,
    required this.data,
    this.size = 196,
    this.label = 'QR code for connecting to this device',
  });

  final String data;
  final double size;

  /// What screen readers say for the code.
  final String label;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    ));
    return Semantics(
      label: label,
      image: true,
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(5),
        decoration: const BoxDecoration(
          color: HlPalette.signWhite,
          borderRadius: BorderRadius.all(Radius.circular(4)),
        ),
        child: CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);

  final QrImage image;

  /// Light margin around the code, in modules, so scanners find its edges.
  static const quiet = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    final cell = size.width / (n + quiet * 2);
    final paint = Paint()
      ..color = HlPalette.asphalt
      ..isAntiAlias = false;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (!image.isDark(y, x)) continue;
        // A hair of overlap so no seams show between neighbouring modules.
        canvas.drawRect(
          Rect.fromLTWH((x + quiet) * cell, (y + quiet) * cell, cell + 0.4, cell + 0.4),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}

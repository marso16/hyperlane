import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/hotspot_code.dart';
import '../../services/hotspot_service.dart';
import '../../services/lan_service.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/lane_marking.dart';

/// Scans a hotspot code shown by another device's Exit screen and joins that
/// Wi-Fi network. Once joined, normal LAN discovery finds the host.
class HotspotScanScreen extends StatefulWidget {
  const HotspotScanScreen({super.key, required this.hotspot, required this.lan});

  final HotspotService hotspot;
  final LanService lan;

  @override
  State<HotspotScanScreen> createState() => _HotspotScanScreenState();
}

class _HotspotScanScreenState extends State<HotspotScanScreen> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);

  bool _busy = false;
  String? _note;
  String? _rejected;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_busy) return;
    final text = capture.barcodes.map((b) => b.rawValue).nonNulls.firstOrNull;
    if (text == null || text == _rejected) return;
    final code = HotspotCode.parse(text);
    if (code == null) {
      setState(() {
        _rejected = text;
        _note = 'That is not a Hyperlane hotspot code. Open Exit on the other device and scan the code there.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      await widget.hotspot.joinNetwork(code.ssid, code.password);
      // Give the Wi-Fi stack a moment to join, then refresh discovery.
      await Future<void>.delayed(const Duration(seconds: 3));
      await widget.lan.start(name: widget.lan.identity.name);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _rejected = text;
        _note = e is HotspotError ? e.message : '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Scaffold(
      backgroundColor: HlPalette.asphalt,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _camera,
            onDetect: _onDetect,
            errorBuilder: (context, error) => _CameraProblem(error: error),
          ),
          const _Viewfinder(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Semantics(
                        button: true,
                        label: 'Back',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: HlPalette.asphalt.withValues(alpha: 0.7),
                              border: Border.all(color: HlPalette.signWhite, width: 1.5),
                              borderRadius: const BorderRadius.all(Radius.circular(2)),
                            ),
                            child: const GlyphIcon(Glyph.back, size: 20, color: HlPalette.signWhite),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        'SCAN HOTSPOT CODE',
                        style: HlText.sign.copyWith(fontSize: 26, color: HlPalette.signWhite),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: HlPalette.asphalt.withValues(alpha: 0.9),
                      border: Border(
                        left: BorderSide(color: _note == null ? p.accent : p.error, width: 4),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _busy
                              ? 'Joining the network...'
                              : _note ?? 'Point the camera at the hotspot code under Exit on the other device.',
                          style: const TextStyle(color: HlPalette.signWhite, fontSize: 14, height: 1.4),
                        ),
                        if (_busy) ...[
                          const SizedBox(height: 12),
                          LaneTrack(lanes: 2, speed: 0.8, color: p.accent),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Square corner brackets in lane amber around the middle of the view.
class _Viewfinder extends StatelessWidget {
  const _Viewfinder();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final side = (box.biggest.shortestSide * 0.66).clamp(160.0, 340.0);
          return Center(
            child: SizedBox.square(
              dimension: side,
              child: CustomPaint(painter: _BracketPainter(HlPalette.of(context).accent)),
            ),
          );
        },
      ),
    );
  }
}

class _BracketPainter extends CustomPainter {
  _BracketPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.square;
    final arm = size.width * 0.18;
    final w = size.width, h = size.height;
    for (final (corner, dx, dy) in [
      (Offset.zero, 1.0, 1.0),
      (Offset(w, 0), -1.0, 1.0),
      (Offset(0, h), 1.0, -1.0),
      (Offset(w, h), -1.0, -1.0),
    ]) {
      canvas.drawLine(corner, corner + Offset(arm * dx, 0), paint);
      canvas.drawLine(corner, corner + Offset(0, arm * dy), paint);
    }
  }

  @override
  bool shouldRepaint(_BracketPainter old) => old.color != color;
}

class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.error});

  final MobileScannerException error;

  @override
  Widget build(BuildContext context) {
    final text = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied =>
        'Hyperlane needs the camera to read the code. Allow it in Android Settings > Apps > Hyperlane > Permissions.',
      MobileScannerErrorCode.unsupported =>
        'This device has no camera Hyperlane can use. Type the SSID and password instead.',
      _ => 'The camera did not start. Close other apps using it and try again.',
    };
    return ColoredBox(
      color: HlPalette.asphalt,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: HlPalette.signWhite, fontSize: 15, height: 1.45),
          ),
        ),
      ),
    );
  }
}

/// Opens the hotspot scanner over the current one.
Future<void> openHotspotScanScreen(BuildContext context, {
  required HotspotService hotspot,
  required LanService lan,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(builder: (_) => HotspotScanScreen(hotspot: hotspot, lan: lan)),
  );
}

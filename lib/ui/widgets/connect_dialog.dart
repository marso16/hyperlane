import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/discovery.dart';
import '../../services/lan_service.dart';
import '../screens/scan_screen.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'glyphs.dart';
import 'lane_marking.dart';
import 'sign_plate.dart';

/// "Connect by IP": for networks where devices cannot see each other
/// automatically (guest Wi-Fi, AP isolation, multicast blocked).
Future<DiscoveredDevice?> showConnectDialog(BuildContext context, LanService lan) {
  return showDialog<DiscoveredDevice>(
    context: context,
    builder: (_) => _ConnectDialog(lan: lan),
  );
}

class _ConnectDialog extends StatefulWidget {
  const _ConnectDialog({required this.lan});
  final LanService lan;

  @override
  State<_ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<_ConnectDialog> {
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final device = await widget.lan.connectByAddress(_text.text);
      if (mounted) Navigator.of(context).pop(device);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final device = await openScanScreen(context, widget.lan);
    if (device != null && mounted) Navigator.of(context).pop(device);
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final border = OutlineInputBorder(
      borderRadius: const BorderRadius.all(Radius.circular(2)),
      borderSide: BorderSide(color: p.line, width: 1.5),
    );
    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.all(20),
      shape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('CONNECT BY IP', style: HlText.sign.copyWith(fontSize: 28, color: p.text)),
              const SizedBox(height: 8),
              Text(
                'Find the address on the other device, under Exit > Direct address.',
                style: TextStyle(color: p.muted, fontSize: 14, height: 1.4),
              ),
              if (Platform.isAndroid) ...[
                const SizedBox(height: 18),
                SignPlate(
                  style: PlateStyle.panel,
                  onPressed: _busy ? null : _scan,
                  child: Row(
                    children: [
                      Expanded(child: Text('SCAN ITS CODE', style: HlText.plate.copyWith(fontSize: 17))),
                      const GlyphIcon(Glyph.arrow, size: 20),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text('OR TYPE THE ADDRESS', style: HlText.marker.copyWith(color: p.muted)),
              ],
              const SizedBox(height: 18),
              TextField(
                controller: _text,
                autofocus: !Platform.isAndroid,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: HlText.mono.copyWith(fontSize: 18, color: p.text),
                cursorColor: p.accent,
                onSubmitted: (_) => _connect(),
                decoration: InputDecoration(
                  hintText: '192.168.1.20',
                  hintStyle: HlText.mono.copyWith(fontSize: 18, color: p.muted),
                  filled: true,
                  fillColor: p.base,
                  border: border,
                  enabledBorder: border,
                  focusedBorder: border.copyWith(borderSide: BorderSide(color: p.accent, width: 2)),
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 16),
                const LaneTrack(lanes: 2, speed: 0.8),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.base,
                    border: Border(left: BorderSide(color: p.error, width: 4)),
                  ),
                  child: Text(_error!, style: TextStyle(color: p.text, fontSize: 14, height: 1.4)),
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: SignPlate(
                      style: PlateStyle.outline,
                      onPressed: _busy ? null : () => Navigator.of(context).pop(),
                      child: const Center(child: Text('CANCEL')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SignPlate(
                      onPressed: _busy ? null : _connect,
                      child: const Center(child: Text('CONNECT')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

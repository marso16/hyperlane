import 'package:material_ui/material_ui.dart';

import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'glyphs.dart';
import 'lane_marking.dart';
import 'markers.dart';
import 'sign_plate.dart';

/// The big speed readout, drawn like a speed-limit sign: a light plate with
/// an inset border, a small caption on top and the number in sign lettering.
class SpeedSign extends StatelessWidget {
  const SpeedSign({super.key, required this.caption, required this.bytesPerSecond});

  /// `SPEED` while rolling, `AVERAGE` when finished.
  final String caption;
  final double bytesPerSecond;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final (value, unit) = bytesPerSecond > 0 ? splitBytes(bytesPerSecond) : ('0', 'MB');
    return Semantics(
      label: '$caption $value $unit per second',
      excludeSemantics: true,
      child: Container(
        width: 190,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: p.text,
          borderRadius: const BorderRadius.all(Radius.circular(6)),
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          decoration: BoxDecoration(
            border: Border.all(color: p.base, width: 3),
            borderRadius: const BorderRadius.all(Radius.circular(3)),
          ),
          child: Column(
            children: [
              Text(caption, style: HlText.plate.copyWith(color: p.base, fontSize: 18, letterSpacing: 3)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: HlText.sign.copyWith(color: p.base, fontSize: 76, height: 1.05),
                ),
              ),
              Text('$unit/S', style: HlText.plate.copyWith(color: p.base, fontSize: 18, letterSpacing: 2)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Short status label and color for a transfer stage.
(String, Color) stageLabel(Transfer t, HlPalette p) => switch (t.stage) {
      TransferStage.waiting => (t.sending ? 'WAITING FOR ${t.peer.name.toUpperCase()}' : 'GETTING READY', p.accent),
      TransferStage.rolling => (t.sending ? 'SENDING' : 'RECEIVING', p.accent),
      TransferStage.reconnecting => ('RECONNECTING', p.accent),
      TransferStage.interrupted => ('CONNECTION LOST', p.error),
      TransferStage.done => (t.sending ? 'DELIVERED' : 'RECEIVED', p.success),
      TransferStage.declined => ('DECLINED', p.error),
      TransferStage.cancelled => ('CANCELLED', p.error),
      TransferStage.failed => ('FAILED', p.error),
    };

/// A transfer in a list: direction tag, peer, a thin lane and the numbers.
/// Tapping it opens the full In transit screen.
class TransferStrip extends StatelessWidget {
  const TransferStrip({super.key, required this.transfer, required this.onOpen});

  final Transfer transfer;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: transfer,
      builder: (context, _) {
        final p = HlPalette.of(context);
        final t = transfer;
        final (label, color) = stageLabel(t, p);
        final numbers = t.stage == TransferStage.rolling && t.speed > 0
            ? '${formatBytes(t.bytes)} / ${formatBytes(t.totalBytes)} · ${formatBytes(t.speed)}/S'
            : '${fileCount(t.files.length)} · ${formatBytes(t.totalBytes)}';
        return SignPlate(
          style: PlateStyle.panel,
          chamfer: 10,
          onPressed: onOpen,
          semanticLabel: '${t.sending ? 'Sending to' : 'Receiving from'} ${t.peer.name}',
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CodeTag(t.sending ? 'OUT' : 'IN', size: 34, inverted: t.active),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.peer.name.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HlText.plate.copyWith(fontSize: 17, color: p.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          numbers,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HlText.mono.copyWith(fontSize: 12, color: p.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(label.split(' ').first, style: HlText.marker.copyWith(color: color)),
                  const SizedBox(width: 10),
                  GlyphIcon(Glyph.arrow, size: 18, color: p.muted),
                ],
              ),
              const SizedBox(height: 12),
              LaneProgress(
                value: t.progress,
                height: 4,
                color: t.stage == TransferStage.done ? p.success : (t.active ? p.accent : p.error),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A left-edged notice block, for warnings and errors.
class EdgeNote extends StatelessWidget {
  const EdgeNote({super.key, required this.text, this.color});

  final String text;

  /// Edge color; defaults to the error red.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: color ?? p.error, width: 4)),
      ),
      child: Text(text, style: TextStyle(color: p.text, fontSize: 14, height: 1.4)),
    );
  }
}

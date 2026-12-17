import 'package:material_ui/material_ui.dart';

import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'glyphs.dart';
import 'lane_marking.dart';

/// The speed as one very large number with its unit beside it, such as
/// `83.4 MB/s`. The number does not jump in width as it changes.
class SpeedSign extends StatelessWidget {
  const SpeedSign({
    super.key,
    required this.caption,
    required this.bytesPerSecond,
    this.size = 200,
    this.color,
  });

  /// Read out to screen readers, such as `Speed` or `Average`.
  final String caption;
  final double bytesPerSecond;

  /// Height of the number in logical pixels.
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final c = color ?? p.text;
    final (value, unit) = bytesPerSecond > 0 ? splitBytes(bytesPerSecond) : ('0', 'MB');
    return Semantics(
      label: '$caption $value $unit per second',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.bottomLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(value, style: HlText.display(size).copyWith(color: c, height: 0.8, letterSpacing: -size * 0.06)),
            SizedBox(width: size * 0.07),
            Padding(
              padding: EdgeInsets.only(bottom: size * 0.03),
              child: Text('$unit/s', style: HlText.display(size * 0.14).copyWith(color: c)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Short status words and colour for a transfer stage.
(String, Color) stageLabel(Transfer t, HlPalette p) => switch (t.stage) {
      TransferStage.waiting => (t.sending ? 'Waiting for ${t.peer.name}' : 'Getting ready', p.accent),
      TransferStage.rolling => (t.sending ? 'Passing' : 'Catching', p.accent),
      TransferStage.reconnecting => ('Reconnecting', p.accent),
      TransferStage.interrupted => ('Connection lost', p.error),
      TransferStage.done => (t.sending ? 'Delivered' : 'Caught', p.success),
      TransferStage.declined => ('Declined', p.error),
      TransferStage.cancelled => ('Cancelled', p.error),
      TransferStage.failed => ('Failed', p.error),
    };

/// A transfer in a list: to or from whom, the numbers, its stage and a thin
/// line of progress along the bottom. Tapping it opens In transit.
class TransferStrip extends StatefulWidget {
  const TransferStrip({super.key, required this.transfer, required this.onOpen});

  final Transfer transfer;
  final VoidCallback onOpen;

  @override
  State<TransferStrip> createState() => _TransferStripState();
}

class _TransferStripState extends State<TransferStrip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.transfer,
      builder: (context, _) {
        final p = HlPalette.of(context);
        final t = widget.transfer;
        final (label, color) = stageLabel(t, p);
        final numbers = t.stage == TransferStage.rolling && t.speed > 0
            ? '${formatBytes(t.bytes)} of ${formatBytes(t.totalBytes)}, ${formatBytes(t.speed)}/s'
            : '${fileCount(t.files.length)}, ${formatBytes(t.totalBytes)}';
        return Semantics(
          button: true,
          label: '${t.sending ? 'Passing to' : 'Catching from'} ${t.peer.name}, $label',
          excludeSemantics: true,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hover = true),
            onExit: (_) => setState(() => _hover = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onOpen,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                color: _hover ? p.raised : Colors.transparent,
                padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        SizedBox(
                          width: 44,
                          child: Text(t.sending ? 'To' : 'From', style: TextStyle(color: p.muted, fontSize: 13)),
                        ),
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.peer.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: p.text, fontSize: 18, fontWeight: FontWeight.w600, letterSpacing: -0.3),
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
                        Container(width: 8, height: 8, color: color),
                        const SizedBox(width: 8),
                        Flexible(
                          flex: 2,
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GlyphIcon(Glyph.arrow, size: 16, color: p.muted),
                      ],
                    ),
                    const SizedBox(height: 12),
                    LaneProgress(
                      value: t.progress,
                      height: 2,
                      color: t.stage == TransferStage.done ? p.success : (t.active ? p.accent : p.error),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A notice set off by a short bar on its left, for warnings and errors.
class EdgeNote extends StatelessWidget {
  const EdgeNote({super.key, required this.text, this.color});

  final String text;

  /// Edge colour; defaults to the error red.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(left: BorderSide(color: color ?? p.error, width: 3)),
      ),
      child: Text(text, style: TextStyle(color: p.text, fontSize: 14, height: 1.4)),
    );
  }
}

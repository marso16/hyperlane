import 'package:material_ui/material_ui.dart';

import '../../services/transfer_hub.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'lane_marking.dart';
import 'markers.dart';
import 'sign_plate.dart';
import 'transit_widgets.dart';

/// Shows a pairing from start to end: reaching the device, the code to
/// compare, waiting for the other user, and the outcome. Returns true when
/// the devices were paired.
Future<bool> showPairDialog(BuildContext context, TransferHub hub, PairState state) async {
  final paired = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PairDialog(hub: hub, state: state),
  );
  return paired ?? false;
}

class _PairDialog extends StatelessWidget {
  const _PairDialog({required this.hub, required this.state});
  final TransferHub hub;
  final PairState state;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    return Dialog(
      backgroundColor: pal.surface,
      insetPadding: const EdgeInsets.all(20),
      shape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.only(topRight: Radius.circular(16), bottomLeft: Radius.circular(16)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ListenableBuilder(
            listenable: state,
            builder: (context, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('PAIR', style: HlText.sign.copyWith(fontSize: 30, color: pal.text)),
                const SizedBox(height: 16),
                Row(
                  children: [
                    CodeTag(state.peer.os, size: 44, inverted: true),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        state.peer.name.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: HlText.plate.copyWith(fontSize: 20, color: pal.text),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const LaneDivider(),
                const SizedBox(height: 18),
                ..._body(context, pal),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, HlPalette pal) {
    final name = state.peer.name;
    final muted = TextStyle(color: pal.muted, fontSize: 14, height: 1.4);
    switch (state.stage) {
      case PairStage.connecting:
        return [
          const LaneTrack(lanes: 2, speed: 0.6),
          const SizedBox(height: 14),
          Text('Reaching $name...', style: muted),
          const SizedBox(height: 22),
          _close(context, false, 'CANCEL'),
        ];
      case PairStage.comparing:
        return [
          _CodeSign(code: state.code ?? ''),
          const SizedBox(height: 16),
          Text(
            state.incoming
                ? '$name wants to pair with this device. Check that its screen shows the same code.'
                : 'Check that $name shows the same code, and answer there too.',
            style: muted,
          ),
          const SizedBox(height: 8),
          Text(
            'Paired devices can be set to send files without asking, and nothing else can pass as them.',
            style: TextStyle(color: pal.muted, fontSize: 12.5, height: 1.4),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: SignPlate(
                  style: PlateStyle.outline,
                  onPressed: () => hub.answerPair(state.id, false),
                  child: const Center(child: Text('NO MATCH')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SignPlate(
                  onPressed: () => hub.answerPair(state.id, true),
                  child: const Center(child: Text('MATCH')),
                ),
              ),
            ],
          ),
        ];
      case PairStage.waiting:
        return [
          _CodeSign(code: state.code ?? '', dim: true),
          const SizedBox(height: 16),
          const LaneTrack(lanes: 2, speed: 0.6),
          const SizedBox(height: 12),
          Text('Waiting for $name to answer.', style: muted),
        ];
      case PairStage.paired:
        return [
          Text('PAIRED', style: HlText.sign.copyWith(fontSize: 40, color: pal.accent)),
          const SizedBox(height: 10),
          Text(
            'You can let $name send files without asking: switch it on in Settings, '
            'or the next time it sends you something.',
            style: muted,
          ),
          const SizedBox(height: 22),
          _close(context, true, 'DONE', primary: true),
        ];
      case PairStage.failed:
        return [
          EdgeNote(text: state.reason ?? 'Nothing was paired.'),
          const SizedBox(height: 22),
          _close(context, false, 'CLOSE'),
        ];
    }
  }

  Widget _close(BuildContext context, bool result, String label, {bool primary = false}) => SignPlate(
    style: primary ? PlateStyle.primary : PlateStyle.outline,
    onPressed: () {
      if (!state.over) hub.cancelPair(state.id);
      Navigator.of(context).pop(result);
    },
    child: Center(child: Text(label)),
  );
}

/// The code, set like a distance sign: two groups of three digits.
class _CodeSign extends StatelessWidget {
  const _CodeSign({required this.code, this.dim = false});
  final String code;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final style = HlText.sign.copyWith(fontSize: 54, letterSpacing: 6, color: dim ? pal.muted : pal.accent);
    final first = code.length >= 3 ? code.substring(0, 3) : code;
    final second = code.length > 3 ? code.substring(3) : '';
    return Semantics(
      label: 'Code ${code.split('').join(' ')}',
      excludeSemantics: true,
      // Shrinks rather than breaks on a narrow phone with large text.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(first, style: style),
            Container(
              width: 18,
              height: 5,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              color: dim ? pal.line : pal.accent,
            ),
            Text(second, style: style),
          ],
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'lane_marking.dart';
import 'markers.dart';
import 'plate_toggle.dart';
import 'sign_plate.dart';
import 'transit_widgets.dart';

/// Asks whether to take an incoming transfer. Returns the started transfer,
/// or null when declined or when the sender gave up first.
Future<Transfer?> showOfferDialog(BuildContext context, TransferHub hub, PendingOffer offer) {
  return showDialog<Transfer>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OfferDialog(hub: hub, offer: offer),
  );
}

class _OfferDialog extends StatefulWidget {
  const _OfferDialog({required this.hub, required this.offer});
  final TransferHub hub;
  final PendingOffer offer;

  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  static const _preview = 5;

  bool _busy = false;
  String? _error;
  bool _closed = false;
  bool _trust = false;

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_watch);
  }

  @override
  void dispose() {
    widget.hub.removeListener(_watch);
    super.dispose();
  }

  /// Closes the dialog if the sender withdrew the offer.
  void _watch() {
    if (_closed || _busy) return;
    if (!widget.hub.offers.any((o) => o.id == widget.offer.id)) {
      _closed = true;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(
        SnackBar(content: Text('${widget.offer.from.name} cancelled before you answered.')),
      );
    }
  }

  Future<void> _accept() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final t = await widget.hub.accept(widget.offer.id);
      if (t != null && _trust) widget.hub.settings.setAutoAccept(widget.offer.from.id, true);
      if (!mounted) return;
      _closed = true;
      Navigator.of(context).pop(t);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e'.replaceFirst('FileSystemException: ', '');
      });
    }
  }

  void _decline() {
    _closed = true;
    widget.hub.decline(widget.offer.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final o = widget.offer;
    return Dialog(
      backgroundColor: pal.surface,
      insetPadding: const EdgeInsets.all(20),
      shape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('INCOMING', style: HlText.sign.copyWith(fontSize: 30, color: pal.text)),
              const SizedBox(height: 16),
              Row(
                children: [
                  CodeTag(o.from.os, size: 44, inverted: true),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.from.name.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HlText.plate.copyWith(fontSize: 20, color: pal.text),
                        ),
                        Text(o.address, style: HlText.mono.copyWith(fontSize: 12, color: pal.muted)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const LaneDivider(),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    splitBytes(o.totalBytes).$1,
                    style: HlText.sign.copyWith(fontSize: 44, color: pal.accent),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Text(
                        '${splitBytes(o.totalBytes).$2} · ${fileCount(o.files.length)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HlText.plate.copyWith(fontSize: 17, color: pal.muted),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final f in o.files.take(_preview))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Container(width: 6, height: 6, color: pal.line),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          p.posix.basename(f.path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: pal.text, fontSize: 14),
                        ),
                      ),
                      Text(formatBytes(f.size), style: HlText.mono.copyWith(fontSize: 12, color: pal.muted)),
                    ],
                  ),
                ),
              if (o.files.length > _preview)
                Text(
                  'and ${o.files.length - _preview} more',
                  style: TextStyle(color: pal.muted, fontSize: 13),
                ),
              if (!widget.hub.settings.isPaired(o.from.id)) ...[
                const SizedBox(height: 14),
                Text(
                  'Encrypted. To let ${o.from.name} send without asking, pair with it from Nearby.',
                  style: TextStyle(color: pal.muted, fontSize: 12.5, height: 1.4),
                ),
              ] else ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Always accept from ${o.from.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: pal.text, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 12),
                    PlateToggle(
                      value: _trust,
                      onChanged: _busy ? (_) {} : (v) => setState(() => _trust = v),
                    ),
                  ],
                ),
              ],
              if (_busy) ...[
                const SizedBox(height: 16),
                const LaneTrack(lanes: 2, speed: 0.8),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                EdgeNote(text: _error!),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: SignPlate(
                      style: PlateStyle.outline,
                      onPressed: _busy ? null : _decline,
                      child: const Center(child: Text('DECLINE')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SignPlate(
                      onPressed: _busy ? null : _accept,
                      child: const Center(child: Text('ACCEPT')),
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

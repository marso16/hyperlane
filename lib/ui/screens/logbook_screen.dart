import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/discovery.dart';
import '../../services/lan_service.dart';
import '../../services/logbook.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';
import 'transit_screen.dart';

/// Logbook: every transfer, sent and received, in a dense list.
class LogbookScreen extends StatelessWidget {
  const LogbookScreen({super.key, required this.logbook, required this.hub, required this.lan});

  final Logbook logbook;
  final TransferHub hub;
  final LanService lan;

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        final pal = HlPalette.of(context);
        return Dialog(
          backgroundColor: pal.surface,
          shape: const BeveledRectangleBorder(
            borderRadius: BorderRadius.only(
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('CLEAR LOGBOOK', style: HlText.sign.copyWith(fontSize: 28, color: pal.text)),
                  const SizedBox(height: 10),
                  Text(
                    'This removes the history only. Received files stay where they are.',
                    style: TextStyle(color: pal.muted, fontSize: 14, height: 1.4),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: SignPlate(
                          style: PlateStyle.outline,
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Center(child: Text('KEEP')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SignPlate(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Center(child: Text('CLEAR')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (ok == true) logbook.clear();
  }

  void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _resend(BuildContext context, Trip trip) async {
    if (trip.direction != TripDirection.sent || trip.outcome != TripOutcome.done) return;
    if (trip.sourcePaths.isEmpty) {
      _say(context, 'This trip has no source paths stored.');
      return;
    }
    // Find the device in nearby or paired.
    DiscoveredDevice? device;
    for (final d in lan.devices) {
      if (d.info.id == trip.peerId || d.info.name == trip.peerName) {
        device = d;
        break;
      }
    }
    if (device == null) {
      _say(context, 'The original device is not nearby. Use Connect by IP to add it.');
      return;
    }
    try {
      final t = await hub.resendTrip(trip, device);
      if (t != null && context.mounted) {
        openTransit(context, hub, t);
      } else if (context.mounted) {
        _say(context, 'Some files could not be found. They may have been moved or deleted.');
      }
    } on StateError catch (e) {
      if (context.mounted) _say(context, e.message);
    } catch (e) {
      if (context.mounted) _say(context, 'Could not resend: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: logbook,
      builder: (context, _) {
        final pal = HlPalette.of(context);
        final trips = logbook.trips;
        final sent = trips.where((t) => t.direction == TripDirection.sent && t.outcome == TripOutcome.done);
        final got = trips.where((t) => t.direction == TripDirection.received && t.outcome == TripOutcome.done);
        int sum(Iterable<Trip> ts) => ts.fold(0, (s, t) => s + t.movedBytes);
        return ScreenFrame(
          title: 'Logbook',
          caption: 'Every trip, sent and received.',
          children: [
            if (trips.isEmpty)
              const LaneEmptyState(message: 'No trips logged yet.')
            else ...[
              Row(
                children: [
                  Expanded(child: _Total(label: 'SENT', bytes: sum(sent))),
                  const SizedBox(width: 2),
                  Expanded(child: _Total(label: 'RECEIVED', bytes: sum(got))),
                ],
              ),
              const SizedBox(height: 24),
              SectionMarker(
                'Trips',
                trailing: Text('${trips.length}', style: HlText.mono.copyWith(color: pal.muted)),
              ),
              const SizedBox(height: 12),
              for (final t in trips) _TripRow(trip: t, onResend: t.direction == TripDirection.sent && t.outcome == TripOutcome.done ? () => _resend(context, t) : null),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerLeft,
                child: SignPlate(
                  style: PlateStyle.outline,
                  onPressed: () => _confirmClear(context),
                  child: const Text('CLEAR LOGBOOK'),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.bytes});
  final String label;
  final int bytes;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final (value, unit) = splitBytes(bytes);
    return Container(
      color: pal.surface,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: HlText.marker.copyWith(color: pal.muted)),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(value, style: HlText.sign.copyWith(fontSize: 34, color: pal.text)),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(unit, style: HlText.plate.copyWith(fontSize: 15, color: pal.muted)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TripRow extends StatelessWidget {
  const _TripRow({required this.trip, this.onResend});
  final Trip trip;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final t = trip;
    final out = t.direction == TripDirection.sent;
    final (tag, color) = switch (t.outcome) {
      TripOutcome.done => ('DONE', pal.success),
      TripOutcome.declined => ('DECLINED', pal.muted),
      TripOutcome.cancelled => ('CANCELLED', pal.error),
      TripOutcome.failed => ('FAILED', pal.error),
    };
    final first = t.firstFile == null ? null : p.posix.basename(t.firstFile!);
    final what = first == null
        ? fileCount(t.files)
        : t.files > 1
            ? '$first +${t.files - 1}'
            : first;
    final speed = t.outcome == TripOutcome.done && t.averageSpeed > 0
        ? '${formatBytes(t.averageSpeed)}/S'
        : '';
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.fromLTRB(0, 10, 14, 10),
      decoration: BoxDecoration(
        color: pal.surface,
        border: Border(left: BorderSide(color: color, width: 3)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 12),
          GlyphIcon(out ? Glyph.arrow : Glyph.back, size: 18, color: out ? pal.accent : pal.text),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${out ? 'TO' : 'FROM'} ${t.peerName.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HlText.plate.copyWith(fontSize: 15, color: pal.text),
                ),
                const SizedBox(height: 2),
                Text(
                  what,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: pal.muted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatBytes(t.outcome == TripOutcome.done ? t.movedBytes : t.totalBytes),
                style: HlText.mono.copyWith(color: pal.text, fontSize: 12),
              ),
              const SizedBox(height: 2),
              Text(
                [if (speed.isNotEmpty) speed, formatAgo(t.when)].join(' · '),
                style: HlText.mono.copyWith(color: pal.muted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 70,
            child: Text(
              tag,
              textAlign: TextAlign.right,
              style: HlText.marker.copyWith(color: color, fontSize: 12, letterSpacing: 1.2),
            ),
          ),
          if (onResend != null) ...[
            const SizedBox(width: 8),
            SignPlate(
              style: PlateStyle.outline,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              onPressed: onResend,
              child: const Text('RESEND', style: TextStyle(fontSize: 11)),
            ),
          ],
        ],
      ),
    );
  }
}

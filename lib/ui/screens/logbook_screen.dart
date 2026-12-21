import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../core/discovery.dart';
import '../../services/lan_service.dart';
import '../../services/logbook.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/markers.dart';
import '../widgets/screen_frame.dart';
import '../widgets/sign_plate.dart';
import 'transit_screen.dart';
import '../widgets/pressable.dart';

/// Log: every trip, passed and caught, as a dense table under two totals.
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
          shape: const RoundedRectangleBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Clear the log', style: HlText.display(28).copyWith(color: pal.text)),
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
                          child: const Center(child: Text('Keep')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SignPlate(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Center(child: Text('Clear')),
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
      _say(context, 'That device is not around. Add it on Pass with "Type a code or address".');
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
      if (context.mounted) _say(context, 'Could not pass again: $e');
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
        final wide = MediaQuery.sizeOf(context).width >= 720;
        return ScreenFrame(
          title: 'Log',
          caption: 'Every trip, passed and caught.',
          children: [
            if (trips.isEmpty)
              const LaneEmptyState(message: 'No trips yet. Everything you pass or catch is written down here.')
            else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _Total(label: 'Passed', bytes: sum(sent), wide: wide)),
                  const SizedBox(width: 24),
                  Expanded(child: _Total(label: 'Caught', bytes: sum(got), wide: wide)),
                ],
              ),
              const SizedBox(height: 36),
              SectionMarker(
                'Trips',
                trailing: Text('${trips.length}', style: TextStyle(color: pal.muted, fontSize: 14)),
              ),
              for (final t in trips)
                _TripRow(
                  trip: t,
                  wide: wide,
                  onResend: t.direction == TripDirection.sent && t.outcome == TripOutcome.done ? () => _resend(context, t) : null,
                ),
              const SizedBox(height: 24),
              Align(
                alignment: Alignment.centerLeft,
                child: SignPlate(
                  style: PlateStyle.outline,
                  onPressed: () => _confirmClear(context),
                  child: const Text('Clear the log'),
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
  const _Total({required this.label, required this.bytes, required this.wide});
  final String label;
  final int bytes;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final (value, unit) = splitBytes(bytes);
    final size = wide ? 72.0 : 44.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: pal.muted, fontSize: 14)),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: value),
              TextSpan(text: ' $unit', style: HlText.display(size * 0.4).copyWith(color: pal.text)),
            ]),
            maxLines: 1,
            style: HlText.display(size).copyWith(color: pal.text),
          ),
        ),
      ],
    );
  }
}

class _TripRow extends StatelessWidget {
  const _TripRow({required this.trip, required this.wide, this.onResend});
  final Trip trip;
  final bool wide;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final t = trip;
    final out = t.direction == TripDirection.sent;
    final (tag, color) = switch (t.outcome) {
      TripOutcome.done => (out ? 'Passed' : 'Caught', pal.success),
      TripOutcome.declined => ('Declined', pal.muted),
      TripOutcome.cancelled => ('Cancelled', pal.error),
      TripOutcome.failed => ('Failed', pal.error),
    };
    final first = t.firstFile == null ? null : p.posix.basename(t.firstFile!);
    final what = first == null
        ? fileCount(t.files)
        : t.files > 1
            ? '$first and ${t.files - 1} more'
            : first;
    final size = formatBytes(t.outcome == TripOutcome.done ? t.movedBytes : t.totalBytes);
    final speed = t.outcome == TripOutcome.done && t.averageSpeed > 0 ? '${formatBytes(t.averageSpeed)}/s' : null;
    final ago = formatAgo(t.when);

    final name = Text.rich(
      TextSpan(children: [
        TextSpan(text: out ? 'To ' : 'From ', style: TextStyle(color: pal.muted, fontWeight: FontWeight.w400)),
        TextSpan(text: t.peerName),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: pal.text, fontSize: 16, fontWeight: FontWeight.w600),
    );
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, color: color),
        const SizedBox(width: 8),
        Text(tag, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600)),
      ],
    );
    final again = onResend == null ? null : _Again(onTap: onResend!);

    if (!wide) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [Expanded(child: name), const SizedBox(width: 10), status]),
            const SizedBox(height: 4),
            Text(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: pal.muted, fontSize: 13)),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [size, ?speed, ago].join(', '),
                    style: HlText.mono.copyWith(color: pal.muted, fontSize: 11.5),
                  ),
                ),
                ?again,
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
      child: Row(
        children: [
          SizedBox(width: 96, child: Text(ago, style: HlText.mono.copyWith(color: pal.muted, fontSize: 11.5))),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                name,
                const SizedBox(height: 2),
                Text(what, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: pal.muted, fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 110,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(size, style: HlText.mono.copyWith(color: pal.text, fontSize: 12)),
                if (speed != null) Text(speed, style: HlText.mono.copyWith(color: pal.muted, fontSize: 11)),
              ],
            ),
          ),
          SizedBox(width: 110, child: Align(alignment: Alignment.centerLeft, child: status)),
          SizedBox(width: 92, child: Align(alignment: Alignment.centerRight, child: again)),
        ],
      ),
    );
  }
}

class _Again extends StatelessWidget {
  const _Again({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          markInset: -5,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Align(
              widthFactor: 1,
              child: Text('Pass again', style: TextStyle(color: p.accent, fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ),
    );
  }
}

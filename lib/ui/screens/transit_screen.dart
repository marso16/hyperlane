import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../services/storage.dart';
import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/glyphs.dart';
import '../widgets/lane_marking.dart';
import '../widgets/markers.dart';
import '../widgets/sign_plate.dart';
import '../widgets/transit_widgets.dart';

/// Opens the In transit screen for [transfer].
Future<void> openTransit(BuildContext context, TransferHub hub, Transfer transfer) {
  return Navigator.of(context).push(PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, _, _) => TransitScreen(hub: hub, transfer: transfer),
    transitionsBuilder: (_, anim, _, child) => FadeTransition(
      opacity: anim,
      child: SlideTransition(
        position: Tween(begin: const Offset(0.04, 0), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOut))
            .animate(anim),
        child: child,
      ),
    ),
  ));
}

/// In transit: one transfer, with the speed sign, its parallel lanes and
/// every file.
class TransitScreen extends StatelessWidget {
  const TransitScreen({super.key, required this.hub, required this.transfer});

  final TransferHub hub;
  final Transfer transfer;

  static const _maxRows = 300;

  void _say(BuildContext context, String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _open(BuildContext context, String path) async {
    try {
      await Storage.openFile(path);
    } catch (e) {
      if (context.mounted) _say(context, e is Exception ? '$e'.replaceFirst('FileSystemException: ', '') : 'Could not open it.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: transfer,
          builder: (context, _) {
            final t = transfer;
            final wide = MediaQuery.sizeOf(context).width >= 620;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                  children: [
                    _TopBar(onBack: () => Navigator.of(context).maybePop()),
                    const SizedBox(height: 18),
                    _Header(transfer: t),
                    const SizedBox(height: 22),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _sign(t),
                          const SizedBox(width: 28),
                          Expanded(child: _Readout(transfer: t)),
                        ],
                      )
                    else ...[
                      Center(child: _sign(t)),
                      const SizedBox(height: 20),
                      _Readout(transfer: t),
                    ],
                    const SizedBox(height: 24),
                    TransitLanes(
                      lanes: t.streams,
                      progress: t.progress,
                      speed: t.speed,
                      color: switch (t.stage) {
                        TransferStage.done => p.success,
                        TransferStage.waiting || TransferStage.rolling || TransferStage.reconnecting => p.accent,
                        _ => p.error,
                      },
                    ),
                    if (t.stage == TransferStage.reconnecting) ...[
                      const SizedBox(height: 20),
                      EdgeNote(
                        color: p.accent,
                        text: t.attempt == 0
                            ? 'Reaching ${t.peer.name} again. It continues where it stopped.'
                            : 'The connection dropped. Trying again (attempt ${t.attempt}). '
                                'Nothing that arrived is sent twice.',
                      ),
                    ],
                    if (t.reason != null && !t.active) ...[
                      const SizedBox(height: 20),
                      EdgeNote(text: t.reason!),
                    ],
                    if (t.note != null) ...[
                      const SizedBox(height: 12),
                      EdgeNote(text: t.note!, color: p.accent),
                    ],
                    const SizedBox(height: 24),
                    _actions(context, t),
                    const SizedBox(height: 32),
                    SectionMarker(
                      'Files',
                      trailing: Text(
                        '${t.finishedFiles.length} / ${t.files.length} DONE',
                        style: HlText.mono.copyWith(color: p.muted),
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (var i = 0; i < math.min(t.files.length, _maxRows); i++)
                      _FileRow(
                        name: t.files[i].path,
                        size: t.files[i].size,
                        progress: t.fileProgress(i),
                        onOpen: t.stage == TransferStage.done && i < t.savedPaths.length
                            ? () => _open(context, t.savedPaths[i])
                            : null,
                      ),
                    if (t.files.length > _maxRows)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          'and ${t.files.length - _maxRows} more',
                          style: TextStyle(color: p.muted, fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _sign(Transfer t) {
    final done = t.stage == TransferStage.done;
    final avg = t.elapsed.inMicroseconds > 0 ? t.bytes / (t.elapsed.inMicroseconds / 1e6) : 0.0;
    return SpeedSign(
      caption: done ? 'AVERAGE' : 'SPEED',
      bytesPerSecond: done ? avg : t.speed,
    );
  }

  Widget _actions(BuildContext context, Transfer t) {
    if (t.active) {
      return SignPlate(
        style: PlateStyle.outline,
        onPressed: () => hub.cancel(t.id),
        child: const Row(
          children: [
            Expanded(child: Text('CANCEL TRANSFER')),
            GlyphIcon(Glyph.cross, size: 20),
          ],
        ),
      );
    }
    if (t.stage == TransferStage.interrupted) {
      return Row(
        children: [
          Expanded(
            child: SignPlate(
              style: PlateStyle.outline,
              onPressed: () => hub.discard(t.id),
              child: Center(child: Text(t.sending ? 'GIVE UP' : 'DISCARD')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SignPlate(
              onPressed: t.sending ? () => hub.resume(t.id) : () => Navigator.of(context).maybePop(),
              child: Center(child: Text(t.sending ? 'RESUME' : 'DONE')),
            ),
          ),
        ],
      );
    }
    final showFolder = t.stage == TransferStage.done &&
        !t.sending &&
        t.savedPaths.isNotEmpty &&
        Storage.canShowFolder;
    final openOne = t.stage == TransferStage.done && !t.sending && t.savedPaths.length == 1;
    return Row(
      children: [
        if (showFolder) ...[
          Expanded(
            child: SignPlate(
              onPressed: () => Storage.showInFolder(t.savedPaths.first),
              child: const Center(child: Text('OPEN FOLDER')),
            ),
          ),
          const SizedBox(width: 10),
        ] else if (openOne) ...[
          Expanded(
            child: SignPlate(
              onPressed: () => _open(context, t.savedPaths.first),
              child: const Center(child: Text('OPEN FILE')),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: SignPlate(
            style: showFolder || openOne ? PlateStyle.outline : PlateStyle.primary,
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Center(child: Text('DONE')),
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack});
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Row(
      children: [
        Semantics(
          button: true,
          label: 'Back',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onBack,
              child: Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: p.line, width: 1.5),
                  borderRadius: const BorderRadius.all(Radius.circular(2)),
                ),
                child: GlyphIcon(Glyph.back, size: 20, color: p.text),
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: Text(
            'IN TRANSIT',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: HlText.sign.copyWith(fontSize: 32, color: p.text),
          ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.transfer});
  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    final (label, color) = stageLabel(t, p);
    return Row(
      children: [
        CodeTag(t.peer.os, size: 46, inverted: true),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t.sending ? 'TO' : 'FROM',
                style: HlText.marker.copyWith(color: p.muted),
              ),
              Text(
                t.peer.name.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HlText.plate.copyWith(fontSize: 24, color: p.text),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Container(width: 10, height: 10, color: color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: HlText.marker.copyWith(color: p.text, letterSpacing: 1.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Readout extends StatelessWidget {
  const _Readout({required this.transfer});
  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    final pct = (t.progress * 100).floor().clamp(0, 100);
    final left = t.remaining;
    String timeLine() {
      if (t.stage == TransferStage.waiting) {
        return t.sending ? 'WAITING FOR AN ANSWER' : 'PREPARING FILES';
      }
      if (t.active) return left == null ? 'ESTIMATING' : '${formatDuration(left)} LEFT';
      return 'TOOK ${formatDuration(t.elapsed)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('$pct', style: HlText.sign.copyWith(fontSize: 64, color: p.text)),
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4),
              child: Text('%', style: HlText.plate.copyWith(fontSize: 22, color: p.muted)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _Line(label: 'MOVED', value: '${formatBytes(t.bytes)} of ${formatBytes(t.totalBytes)}'),
        _Line(label: 'FILES', value: '${t.files.length}'),
        _Line(label: 'LANES', value: '${t.streams}'),
        _Line(label: 'TIME', value: timeLine()),
        if (t.saveDir != null) _Line(label: 'SAVE TO', value: t.saveDir!),
      ],
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 78, child: Text(label, style: HlText.marker.copyWith(color: p.muted))),
          Expanded(
            child: Text(value, style: HlText.mono.copyWith(color: p.text, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.name, required this.size, required this.progress, this.onOpen});

  final String name;
  final int size;
  final double progress;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final done = progress >= 1;
    final row = Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      color: pal.surface,
      child: Column(
        children: [
          Row(
            children: [
              Container(width: 8, height: 8, color: done ? pal.success : (progress > 0 ? pal.accent : pal.line)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  p.posix.basename(name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: pal.text, fontSize: 14),
                ),
              ),
              const SizedBox(width: 10),
              Text(formatBytes(size), style: HlText.mono.copyWith(color: pal.muted, fontSize: 12)),
              if (onOpen != null) ...[
                const SizedBox(width: 10),
                GlyphIcon(Glyph.arrow, size: 14, color: pal.accent),
              ],
            ],
          ),
          if (progress > 0 && !done) ...[
            const SizedBox(height: 8),
            LaneProgress(value: progress, height: 3),
          ],
        ],
      ),
    );
    if (onOpen == null) return row;
    return Semantics(
      button: true,
      label: 'Open ${p.posix.basename(name)}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onOpen, child: row),
      ),
    );
  }
}

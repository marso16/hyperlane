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
import '../widgets/sign_plate.dart';
import '../widgets/transit_widgets.dart';

/// Opens the In transit screen for [transfer].
Future<void> openTransit(BuildContext context, TransferHub hub, Transfer transfer) {
  final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return Navigator.of(context).push(PageRouteBuilder<void>(
    transitionDuration: Duration(milliseconds: still ? 0 : 260),
    reverseTransitionDuration: Duration(milliseconds: still ? 0 : 180),
    pageBuilder: (_, _, _) => TransitScreen(hub: hub, transfer: transfer),
    transitionsBuilder: (_, anim, _, child) => FadeTransition(
      opacity: anim,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.03), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOutCubic))
            .animate(anim),
        child: child,
      ),
    ),
  ));
}

/// In transit: one transfer. The speed in very large type, how far it is,
/// one thin lane per stream, and every file in a table.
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
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: transfer,
          builder: (context, _) {
            final t = transfer;
            final width = MediaQuery.sizeOf(context).width;
            final wide = width >= 720;
            final side = wide ? 48.0 : 20.0;
            final pal = HlPalette.of(context);
            final tone = switch (t.stage) {
              TransferStage.done => pal.success,
              TransferStage.waiting || TransferStage.rolling || TransferStage.reconnecting => pal.accent,
              _ => pal.error,
            };

            final notes = <Widget>[
              if (t.stage == TransferStage.reconnecting)
                EdgeNote(
                  color: pal.accent,
                  text: t.attempt == 0
                      ? 'Reaching ${t.peer.name} again. It continues where it stopped.'
                      : 'The connection dropped. Trying again (attempt ${t.attempt}). '
                          'Nothing that arrived is sent twice.',
                ),
              if (t.reason != null && !t.active) EdgeNote(text: t.reason!),
              if (t.note != null) EdgeNote(text: t.note!, color: pal.accent),
            ];

            final table = _FileTable(
              transfer: t,
              maxRows: _maxRows,
              onOpen: (i) => _open(context, t.savedPaths[i]),
            );

            final children = wide
                ? <Widget>[
                    _Back(onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(height: 20),
                    _Title(transfer: t, wide: true),
                    const SizedBox(height: 18),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: _speed(t, size: math.min(200, width * 0.15))),
                        const SizedBox(width: 24),
                        _Percent(transfer: t, size: 72, color: tone),
                      ],
                    ),
                    const SizedBox(height: 26),
                    LaneProgress(value: t.progress, height: 14, color: tone),
                    const SizedBox(height: 14),
                    TransitLanes(lanes: t.streams, progress: t.progress, speed: t.speed, color: tone, gap: 7),
                    for (final n in notes) ...[const SizedBox(height: 16), n],
                    const SizedBox(height: 28),
                    table,
                  ]
                : <Widget>[
                    _Back(onTap: () => Navigator.of(context).maybePop()),
                    const SizedBox(height: 14),
                    _Title(transfer: t, wide: false),
                    const SizedBox(height: 22),
                    _speed(t, size: math.min(124, width * 0.3)),
                    for (final n in notes) ...[const SizedBox(height: 14), n],
                  ];

            final list = ListView(
              padding: EdgeInsets.fromLTRB(wide ? side : 0, wide ? 28 : 16, wide ? side : 0, 24),
              children: wide
                  ? children
                  : [
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: side),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                      ),
                      const SizedBox(height: 28),
                      Container(height: 1, color: pal.rule),
                      SizedBox(
                        height: 300,
                        child: TransitFlood(
                          lanes: t.streams,
                          progress: t.progress,
                          speed: t.speed,
                          color: tone,
                          child: _FloodLabels(transfer: t),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(side, 20, side, 0),
                        child: table,
                      ),
                    ],
            );

            return Column(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1000), child: list),
                  ),
                ),
                _Actions(
                  hub: hub,
                  transfer: t,
                  wide: wide,
                  onOpen: (path) => _open(context, path),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _speed(Transfer t, {required double size}) {
    final done = t.stage == TransferStage.done;
    final avg = t.elapsed.inMicroseconds > 0 ? t.bytes / (t.elapsed.inMicroseconds / 1e6) : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (done) const _Small('Average'),
        SpeedSign(
          caption: done ? 'Average' : 'Speed',
          bytesPerSecond: done ? avg : t.speed,
          size: size,
        ),
      ],
    );
  }
}

class _Small extends StatelessWidget {
  const _Small(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: TextStyle(color: p.muted, fontSize: 13)),
    );
  }
}

class _Back extends StatelessWidget {
  const _Back({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: 'Back',
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlyphIcon(Glyph.back, size: 18, color: p.text),
                  const SizedBox(width: 8),
                  Text('Back', style: TextStyle(color: p.text, fontSize: 15, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Passing 216 files to Office PC", the time left, and the stage.
class _Title extends StatelessWidget {
  const _Title({required this.transfer, required this.wide});

  final Transfer transfer;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    final (label, color) = stageLabel(t, p);
    final files = fileCount(t.files.length);
    final verb = switch ((t.sending, t.stage)) {
      (true, TransferStage.done) => 'Passed',
      (false, TransferStage.done) => 'Caught',
      (true, _) when t.active => 'Passing',
      (false, _) when t.active => 'Catching',
      (true, _) => 'Tried to pass',
      (false, _) => 'Tried to catch',
    };
    final toFrom = t.sending ? 'to' : 'from';
    final time = _timeLine(t);

    final status = Row(
      children: [
        Container(width: 8, height: 8, color: color),
        const SizedBox(width: 8),
        Text(label, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600)),
        if (t.saveDir != null && !t.sending) ...[
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              'into ${t.saveDir}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: HlText.mono.copyWith(color: p.muted, fontSize: 12),
            ),
          ),
        ],
      ],
    );

    if (wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: '$verb $files $toFrom '),
                    TextSpan(text: t.peer.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.text, fontSize: 20, fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: 16),
              Text(time, style: HlText.mono.copyWith(color: p.muted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 8),
          status,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('$verb $files', style: TextStyle(color: p.muted, fontSize: 13))),
            Text(time, style: HlText.mono.copyWith(color: p.muted, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '$toFrom ${t.peer.name}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.text, fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.8),
        ),
        const SizedBox(height: 8),
        status,
      ],
    );
  }
}

String _timeLine(Transfer t) {
  if (t.stage == TransferStage.waiting) {
    return t.sending ? 'Waiting for an answer' : 'Preparing files';
  }
  final left = t.remaining;
  if (t.active) return left == null ? 'Estimating' : '${formatDuration(left)} left';
  return 'Took ${formatDuration(t.elapsed)}';
}

/// "61%" and "1.12 of 1.84 GB" under it.
class _Percent extends StatelessWidget {
  const _Percent({required this.transfer, required this.size, required this.color});

  final Transfer transfer;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    final pct = (t.progress * 100).floor().clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Semantics(
          label: '$pct percent',
          excludeSemantics: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$pct', style: HlText.display(size).copyWith(color: color, height: 0.85)),
              Text('%', style: HlText.display(size).copyWith(color: color, height: 0.85)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(_moved(t), style: TextStyle(color: p.muted, fontSize: 14)),
      ],
    );
  }
}

String _moved(Transfer t) => '${formatBytes(t.bytes)} of ${formatBytes(t.totalBytes)}';

/// The words that sit on the phone's flood.
class _FloodLabels extends StatelessWidget {
  const _FloodLabels({required this.transfer});

  final Transfer transfer;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    final pct = (t.progress * 100).floor().clamp(0, 100);
    // Words sit on the flood once it has risen past them.
    final onFlood = t.progress > 0.75;
    final c = onFlood ? p.onAccent : p.text;
    final left = t.files.length - t.finishedFiles.length;
    final next = t.active
        ? [for (var i = 0; i < t.files.length; i++) if (!t.finishedFiles.contains(i)) i].firstOrNull
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  next == null ? '' : 'Next: ${_baseName(t.files[next].path)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: c, fontSize: 13),
                ),
              ),
              if (t.active && left > 0) Text('$left to go', style: TextStyle(color: c, fontSize: 13)),
            ],
          ),
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                label: '$pct percent',
                excludeSemantics: true,
                child: Text('$pct%', style: HlText.display(64).copyWith(color: p.onAccent, height: 0.85)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${_moved(t)}\n${t.streams == 1 ? '1 lane' : '${t.streams} lanes'}, encrypted',
                  textAlign: TextAlign.right,
                  style: TextStyle(color: p.onAccent, fontSize: 13, height: 1.45),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Every file as a row: number, name, size, and its state.
class _FileTable extends StatelessWidget {
  const _FileTable({required this.transfer, required this.maxRows, required this.onOpen});

  final Transfer transfer;
  final int maxRows;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final t = transfer;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('Files', style: TextStyle(color: pal.muted, fontSize: 14))),
            Text(
              '${t.finishedFiles.length} of ${t.files.length} done',
              style: TextStyle(color: pal.muted, fontSize: 14),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(height: 1, color: pal.rule),
        for (var i = 0; i < math.min(t.files.length, maxRows); i++)
          _FileRow(
            index: i + 1,
            name: t.files[i].path,
            size: t.files[i].size,
            wide: wide,
            done: t.finishedFiles.contains(i) || t.stage == TransferStage.done,
            progress: t.fileProgress(i),
            stopped: !t.active && t.stage != TransferStage.done,
            onOpen: t.stage == TransferStage.done && !t.sending && i < t.savedPaths.length ? () => onOpen(i) : null,
          ),
        if (t.files.length > maxRows)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('and ${t.files.length - maxRows} more', style: TextStyle(color: pal.muted, fontSize: 13)),
          ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.index,
    required this.name,
    required this.size,
    required this.wide,
    required this.done,
    required this.progress,
    required this.stopped,
    this.onOpen,
  });

  final int index;
  final String name;
  final int size;
  final bool wide;
  final bool done;
  final double progress;
  final bool stopped;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final (word, color) = done
        ? (onOpen != null ? 'Open' : 'Done', pal.success)
        : progress > 0
            ? (stopped ? 'Stopped at ${(progress * 100).floor()}%' : '${(progress * 100).floor()}%', stopped ? pal.error : pal.accent)
            : (stopped ? 'Not sent' : 'Waiting', pal.muted);
    final state = KeyedSubtree(
      key: ValueKey(word.startsWith(RegExp(r'\d')) ? 'moving' : word),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              word,
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    final row = Container(
      constraints: const BoxConstraints(minHeight: 44),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
      child: Row(
        children: [
          SizedBox(
            width: wide ? 56 : 34,
            child: Text(index.toString().padLeft(2, '0'), style: HlText.mono.copyWith(color: pal.muted, fontSize: 11)),
          ),
          Expanded(
            child: Text(
              p.posix.basename(name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: pal.text, fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: wide ? 110 : 72,
            child: Text(formatBytes(size), style: HlText.mono.copyWith(color: pal.text, fontSize: 12)),
          ),
          SizedBox(
            width: wide ? 160 : 86,
            child: ClipRect(
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: still ? 0 : 350),
                switchInCurve: const Cubic(0.2, 0.8, 0.2, 1),
                transitionBuilder: (child, anim) => SlideTransition(
                  position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(anim),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, ?current],
                ),
                child: state,
              ),
            ),
          ),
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

/// What can be done now, along the bottom.
class _Actions extends StatelessWidget {
  const _Actions({required this.hub, required this.transfer, required this.wide, required this.onOpen});

  final TransferHub hub;
  final Transfer transfer;
  final bool wide;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final t = transfer;
    void back() => Navigator.of(context).maybePop();

    // (label, action, primary)
    final List<(String, VoidCallback, bool)> actions;
    if (t.active) {
      actions = [
        (t.sending ? 'Stop passing' : 'Stop catching', () => hub.cancel(t.id), false),
        (wide ? 'Hide this, keep going' : 'Hide, keep going', back, false),
      ];
    } else if (t.stage == TransferStage.interrupted) {
      actions = t.sending
          ? [('Resume', () => hub.resume(t.id), true), ('Give up', () => hub.discard(t.id), false)]
          : [('Done', back, true), ('Discard', () => hub.discard(t.id), false)];
    } else {
      final showFolder = t.stage == TransferStage.done && !t.sending && t.savedPaths.isNotEmpty && Storage.canShowFolder;
      final openOne = t.stage == TransferStage.done && !t.sending && t.savedPaths.length == 1;
      actions = [
        if (showFolder)
          ('Open folder', () => Storage.showInFolder(t.savedPaths.first), true)
        else if (openOne)
          ('Open file', () => onOpen(t.savedPaths.first), true),
        ('Done', back, !(showFolder || openOne)),
      ];
    }

    if (!wide) {
      return Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: p.rule))),
        child: Row(
          children: [
            for (final (i, a) in actions.indexed)
              Expanded(
                child: _BarButton(
                  label: a.$1,
                  onTap: a.$2,
                  primary: a.$3,
                  // The second word on a phone bar is the quieter way out.
                  accentText: !a.$3 && i == 1 && t.active,
                  divider: i < actions.length - 1,
                ),
              ),
          ],
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 1000),
        padding: const EdgeInsets.fromLTRB(48, 16, 48, 28),
        child: Row(
          children: [
            for (final (i, a) in actions.indexed) ...[
              if (i > 0) const SizedBox(width: 20),
              if (!a.$3 && i > 0 && t.active)
                _LinkButton(label: a.$1, onTap: a.$2)
              else
                SignPlate(
                  style: a.$3 ? PlateStyle.primary : PlateStyle.outline,
                  onPressed: a.$2,
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                  child: Text(a.$1),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LinkButton extends StatelessWidget {
  const _LinkButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Center(
              child: Text(label, style: TextStyle(color: p.accent, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.onTap,
    required this.primary,
    required this.accentText,
    required this.divider,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool accentText;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary ? p.accent : p.base,
            border: divider ? Border(right: BorderSide(color: p.rule)) : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: primary ? p.onAccent : (accentText ? p.accent : p.text),
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

String _baseName(String rel) => p.posix.basename(rel);

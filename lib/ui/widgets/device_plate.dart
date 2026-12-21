import 'package:material_ui/material_ui.dart';

import '../../core/discovery.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'glyphs.dart';
import 'pressable.dart';

/// The word for an OS code from discovery.
String osName(String code) => switch (code) {
      'WIN' => 'Windows',
      'AND' => 'Android',
      'LNX' || 'LIN' => 'Linux',
      'MAC' => 'macOS',
      'IOS' => 'iPhone',
      'WEB' => 'Browser',
      _ => code,
    };

/// A nearby device as one full-width row in "Around you": a row number, the
/// name in large type, what it is underneath, and the action on the right.
///
/// [highlight] fills the row with the accent while files are dragged over
/// it, so it is clear where they will go.
class DevicePlate extends StatefulWidget {
  const DevicePlate({
    super.key,
    required this.device,
    required this.onTap,
    this.autofocus = false,
    this.index,
    this.paired = false,
    this.onPair,
    this.selected = false,
    this.onSelect,
    this.selectionMode = false,
    this.highlight = false,
    this.highlightLabel,
    this.actionLabel = 'Pass',
  });

  final DiscoveredDevice device;
  final VoidCallback onTap;

  /// Take the keyboard focus when shown (the first row on a TV).
  final bool autofocus;

  /// 1-based position in the list, shown as `01`.
  final int? index;
  final bool paired;

  /// Starts pairing; null hides the "Pair first" action.
  final VoidCallback? onPair;

  /// Whether this device is selected for multi-send.
  final bool selected;

  /// Called when the row is tapped in selection mode.
  final VoidCallback? onSelect;

  /// When true, a square check box replaces the action.
  final bool selectionMode;

  /// Files are being dragged over this row.
  final bool highlight;

  /// What the row says while highlighted, such as "Let go to pass 3 files".
  final String? highlightLabel;

  /// The action word on the right of a paired or ready device.
  final String actionLabel;

  @override
  State<DevicePlate> createState() => _DevicePlateState();
}

class _DevicePlateState extends State<DevicePlate> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final d = widget.device;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final hot = widget.highlight;
    final fg = hot ? p.onAccent : (d.outdated ? p.muted : p.text);
    final sub = hot ? p.onAccent.withValues(alpha: 0.85) : p.muted;

    final meta = [
      osName(d.info.os),
      if (d.outdated) 'runs an older Hyperlane, update it' else if (widget.paired) 'paired' else 'not paired yet',
      if (d.manual) 'added by address',
    ].join(', ');

    Widget action;
    if (widget.selectionMode) {
      action = _SelectionBox(checked: widget.selected, color: hot ? p.onAccent : p.accent);
    } else if (hot) {
      action = Text(
        widget.highlightLabel ?? 'Let go to pass',
        style: HlText.plate.copyWith(fontSize: wide ? 18 : 15, color: p.onAccent),
      );
    } else if (d.outdated) {
      action = const SizedBox.shrink();
    } else if (widget.onPair != null) {
      action = _PairAction(onPair: widget.onPair!, name: d.info.name);
    } else {
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.actionLabel, style: HlText.plate.copyWith(fontSize: wide ? 17 : 15, color: p.accent)),
          const SizedBox(width: 8),
          GlyphIcon(Glyph.arrow, size: 16, color: p.accent),
        ],
      );
    }

    final row = AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      constraints: BoxConstraints(minHeight: wide ? 96 : 76),
      padding: EdgeInsets.symmetric(horizontal: wide ? 48 : 20, vertical: 12),
      decoration: BoxDecoration(
        color: hot ? p.accent : (_hover ? p.raised : Colors.transparent),
        border: Border(bottom: BorderSide(color: p.rule)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: wide ? 72 : 30,
            child: Text(
              widget.index == null ? '' : widget.index!.toString().padLeft(2, '0'),
              style: HlText.mono.copyWith(fontSize: 11.5, color: sub),
            ),
          ),
          Expanded(
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          d.info.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: HlText.display(48).copyWith(color: fg),
                        ),
                      ),
                      const SizedBox(width: 20),
                      Flexible(
                        child: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: sub)),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.info.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: HlText.display(28).copyWith(color: fg),
                      ),
                      const SizedBox(height: 4),
                      Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: sub, height: 1.3)),
                    ],
                  ),
          ),
          const SizedBox(width: 16),
          action,
        ],
      ),
    );

    final onTap = widget.selectionMode ? widget.onSelect : widget.onTap;
    return Semantics(
      button: true,
      selected: widget.selectionMode && widget.selected,
      label: d.outdated
          ? '${d.info.name}, runs an older Hyperlane'
          : '${widget.actionLabel} to ${d.info.name}${widget.paired ? ', paired' : ''}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(onTap: onTap, autofocus: widget.autofocus, child: row),
      ),
    );
  }
}

/// "Pair first": its own tap target, so tapping it never sends.
class _PairAction extends StatelessWidget {
  const _PairAction({required this.onPair, required this.name});

  final VoidCallback onPair;
  final String name;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      label: 'Pair with $name',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: onPair,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(border: Border.all(color: p.rule)),
            child: Text('Pair first', style: HlText.plate.copyWith(fontSize: 14, color: p.text)),
          ),
        ),
      ),
    );
  }
}

class _SelectionBox extends StatelessWidget {
  const _SelectionBox({required this.checked, required this.color});
  final bool checked;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 26,
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: checked ? color : p.rule, width: 1.5),
        color: checked ? color : Colors.transparent,
      ),
      child: checked ? GlyphIcon(Glyph.check, size: 16, color: p.onAccent) : null,
    );
  }
}

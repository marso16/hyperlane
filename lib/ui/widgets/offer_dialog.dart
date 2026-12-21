import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../services/transfer_hub.dart';
import '../format.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import 'glyphs.dart';
import 'lane_marking.dart';
import 'pressable.dart';

/// Asks whether to catch an incoming transfer. The whole window turns blue
/// and says who wants to pass what, with one big "Catch it" and a quiet
/// "Not now". Returns the started transfer, or null when declined or when
/// the sender gave up first.
Future<Transfer?> showOfferDialog(BuildContext context, TransferHub hub, PendingOffer offer) {
  final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  return showGeneralDialog<Transfer>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Incoming files',
    barrierColor: Colors.transparent,
    transitionDuration: Duration(milliseconds: still ? 0 : 550),
    pageBuilder: (context, _, _) => _OfferTakeover(hub: hub, offer: offer),
    transitionBuilder: (context, anim, _, child) {
      // A wipe up from the bottom edge, like a page being pulled over.
      final t = const Cubic(0.8, 0, 0.2, 1).transform(anim.value);
      return ClipRect(clipper: _WipeUp(t), child: child);
    },
  );
}

class _WipeUp extends CustomClipper<Rect> {
  _WipeUp(this.t);

  final double t;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, size.height * (1 - t), size.width, size.height);

  @override
  bool shouldReclip(_WipeUp old) => old.t != t;
}

class _OfferTakeover extends StatefulWidget {
  const _OfferTakeover({required this.hub, required this.offer});

  final TransferHub hub;
  final PendingOffer offer;

  @override
  State<_OfferTakeover> createState() => _OfferTakeoverState();
}

class _OfferTakeoverState extends State<_OfferTakeover> with SingleTickerProviderStateMixin {
  static const _preview = 5;

  bool _busy = false;
  String? _error;
  bool _closed = false;
  bool _trust = false;

  /// Lifts the words and buttons in after the wipe.
  late final _rise = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000));

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_watch);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      _rise.value = 1;
    } else if (_rise.value == 0 && !_rise.isAnimating) {
      _rise.forward();
    }
  }

  @override
  void dispose() {
    widget.hub.removeListener(_watch);
    _rise.dispose();
    super.dispose();
  }

  /// Closes the takeover if the sender withdrew the offer.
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

  /// Fades and lifts [child] in, starting at [from] of the way through.
  Widget _rising(double from, Widget child) {
    final curve = CurvedAnimation(
      parent: _rise,
      curve: Interval(from, (from + 0.5).clamp(0, 1), curve: const Cubic(0.2, 0.8, 0.2, 1)),
    );
    return AnimatedBuilder(
      animation: curve,
      builder: (context, child) => Opacity(
        opacity: curve.value,
        child: Transform.translate(offset: Offset(0, 40 * (1 - curve.value)), child: child),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = HlPalette.of(context);
    final o = widget.offer;
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 720;
    final paired = widget.hub.settings.isPaired(o.from.id);
    final fg = pal.onAccent;
    final soft = fg.withValues(alpha: 0.35);
    final (amount, unit) = splitBytes(o.totalBytes);
    final what = o.files.length == 1 ? '1 file' : '${o.files.length} files';
    // Keep the big line on one line on narrow phones.
    final big = wide ? 150.0 : (size.width < 360 ? 76.0 : 96.0);

    final header = Row(
      children: [
        Text('Catch', style: TextStyle(color: fg, fontSize: 13)),
        const Spacer(),
        Text(o.address, style: HlText.mono.copyWith(color: fg, fontSize: 12)),
      ],
    );

    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(text: o.from.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            const TextSpan(text: ' wants to pass you'),
          ]),
          style: TextStyle(color: fg, fontSize: wide ? 24 : 20, height: 1.3),
        ),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(what, maxLines: 1, style: HlText.display(big).copyWith(color: fg, height: 0.9)),
        ),
        const SizedBox(height: 10),
        Text('$amount $unit', style: HlText.display(wide ? 40 : 32, weight: FontWeight.w500).copyWith(color: fg)),
      ],
    );

    final files = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: fg.withValues(alpha: 0.6)),
        for (final f in o.files.take(_preview))
          Container(
            height: 42,
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: soft))),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    p.posix.basename(f.path),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontSize: 15),
                  ),
                ),
                const SizedBox(width: 12),
                Text(formatBytes(f.size), style: HlText.mono.copyWith(fontSize: 12, color: fg)),
              ],
            ),
          ),
        if (o.files.length > _preview)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('and ${o.files.length - _preview} more', style: TextStyle(color: fg, fontSize: 14)),
          ),
        const SizedBox(height: 12),
        Text(
          o.from.os == 'WEB'
              ? 'From the page you opened for a browser, on this network. Plain HTTP, not encrypted: catch it only if you expect it.'
              : paired
                  ? 'Paired, so it is really ${o.from.name}. Encrypted on the way.'
                  : 'Encrypted. To let ${o.from.name} pass you files without asking, pair with it from Pass.',
          style: TextStyle(color: fg, fontSize: 13, height: 1.5),
        ),
      ],
    );

    final buttons = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (paired)
          _Check(
            label: 'Always catch from ${o.from.name}',
            value: _trust,
            onChanged: _busy ? null : (v) => setState(() => _trust = v),
          ),
        if (_busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: LaneTrack(lanes: 2, speed: 0.8, color: fg),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(_error!, style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 6),
        _CatchButton(onTap: _busy ? null : _accept),
        const SizedBox(height: 6),
        _NotNow(onTap: _busy ? null : _decline),
      ],
    );

    return Material(
      color: pal.accent,
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Padding(
              padding: EdgeInsets.fromLTRB(wide ? 48 : 20, wide ? 36 : 22, wide ? 48 : 20, wide ? 36 : 26),
              child: CustomScrollView(
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(height: 2, color: fg),
                        const SizedBox(height: 10),
                        header,
                        SizedBox(height: wide ? 64 : 44),
                        _rising(0.3, headline),
                        const SizedBox(height: 30),
                        _rising(0.45, files),
                        const Spacer(),
                        const SizedBox(height: 24),
                        _rising(0.6, buttons),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Catch it": white on blue, the one thing to press.
class _CatchButton extends StatefulWidget {
  const _CatchButton({required this.onTap});

  final VoidCallback? onTap;

  @override
  State<_CatchButton> createState() => _CatchButtonState();
}

class _CatchButtonState extends State<_CatchButton> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final enabled = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Catch it',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          autofocus: true,
          markColor: p.onAccent,
          markInset: -5,
          onFocusMark: (v) => setState(() => _focus = v),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 68,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            color: enabled ? ((_hover || _focus) ? p.text : p.onAccent) : p.onAccent.withValues(alpha: 0.6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Catch it',
                    style: TextStyle(
                      color: (_hover || _focus) && enabled ? p.base : p.accent,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                Transform.rotate(
                  angle: 1.5708,
                  child: GlyphIcon(Glyph.arrow, size: 22, color: (_hover || _focus) && enabled ? p.base : p.accent),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NotNow extends StatelessWidget {
  const _NotNow({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: 'Not now',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: onTap != null ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Pressable(
          onTap: onTap,
          markColor: p.onAccent,
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            alignment: Alignment.centerLeft,
            child: Text(
              'Not now',
              style: TextStyle(
                color: p.onAccent,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: p.onAccent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A square tick box in white, for use on the accent.
class _Check extends StatelessWidget {
  const _Check({required this.label, required this.value, required this.onChanged});

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final fg = p.onAccent;
    return Semantics(
      checked: value,
      label: label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Pressable(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          markColor: fg,
          markInset: -4,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: value ? fg : Colors.transparent,
                    border: Border.all(color: fg, width: 1.5),
                  ),
                  child: value ? Center(child: GlyphIcon(Glyph.check, size: 15, color: p.accent)) : null,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: TextStyle(color: fg, fontSize: 14))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

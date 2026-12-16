import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/android_glue.dart';
import '../../services/hotspot_service.dart';
import '../../services/launch_paths.dart';
import '../../services/notifications.dart';
import '../../services/transfer_hub.dart';
import '../../update/update_controller.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/lane_h_mark.dart';
import '../widgets/markers.dart';
import '../widgets/offer_dialog.dart';
import '../widgets/pair_dialog.dart';
import 'exit_screen.dart';
import 'logbook_screen.dart';
import 'onramp_screen.dart';
import 'settings_screen.dart';
import 'transit_screen.dart';
import 'updates_section.dart';

/// Top-level navigation, styled like numbered highway exits.
///
/// Wide windows (Windows desktop, tablets) get a left rail; phones get a flat
/// bottom bar. Neither uses pill indicators or round icon buttons: the active
/// tab is marked with an amber lane bar.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.hub,
    required this.updates,
    this.android,
    this.hotspot,
    this.initialPaths = const [],
  });

  final TransferHub hub;
  final UpdateController updates;

  /// "Share to Hyperlane" arrives through it on Android.
  final AndroidGlue? android;

  /// Local-only hotspot control (Android only).
  final HotspotService? hotspot;

  /// File or folder paths passed when the app was started.
  final List<String> initialPaths;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _tabs = ['On-ramp', 'Exit', 'Logbook', 'Settings'];
  static const _settingsTab = 3;

  int _index = 0;

  /// Offers already shown, so each one is asked about once.
  final _asked = <String>{};
  bool _asking = false;
  StreamSubscription<int>? _shares;
  StreamSubscription<Transfer>? _auto;
  StreamSubscription<PairState>? _pairs;
  AppLifecycleListener? _lifecycle;

  /// Files are being dragged over the window.
  bool _dragging = false;

  static final _desktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static const _windowsChannel = MethodChannel('dev.hyperlane/windows');

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_onHub);
    _shares = widget.android?.shared.listen(_onShared);
    _auto = widget.hub.autoAccepted.listen(_onAutoAccepted);
    _pairs = widget.hub.incomingPairs.listen(_onPairAsked);
    NotificationService.instance.init();
    if (widget.initialPaths.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadExternalPaths(widget.initialPaths));
    }
    if (Platform.isWindows) {
      // The user may have changed the network or the firewall elsewhere.
      _lifecycle = AppLifecycleListener(onResume: () => widget.hub.lan.firewall.check());
      _windowsChannel.setMethodCallHandler(_onWindowsCall);
      WidgetsBinding.instance.addPostFrameCallback((_) => _takePendingWindowsPaths());
    }
  }

  Future<void> _onWindowsCall(MethodCall call) async {
    if (call.method == 'openPaths' && call.arguments is List) {
      final paths = [for (final a in call.arguments as List) '$a'];
      await _loadExternalPaths(paths);
    }
  }

  Future<void> _takePendingWindowsPaths() async {
    try {
      final pending = await _windowsChannel.invokeListMethod<String>('takePendingPaths');
      if (pending != null && pending.isNotEmpty) {
        await _loadExternalPaths(pending);
      }
    } catch (_) {}
  }

  Future<void> _loadExternalPaths(Iterable<String> rawPaths) async {
    if (!mounted) return;
    final res = await loadPathsOntoRamp(widget.hub, rawPaths);
    if (!mounted || res.offered == 0) return;
    setState(() => _index = 0);
    _say(describeLoadedItems(res.offered, res.added));
  }

  @override
  void dispose() {
    if (Platform.isWindows) _windowsChannel.setMethodCallHandler(null);
    widget.hub.removeListener(_onHub);
    _shares?.cancel();
    _auto?.cancel();
    _pairs?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Files and folders dropped anywhere on the window go onto the ramp.
  Future<void> _onDrop(DropDoneDetails details) async {
    setState(() {
      _dragging = false;
      _index = 0;
    });
    final res = await loadPathsOntoRamp(
      widget.hub,
      [for (final item in details.files) item.path],
    );
    if (!mounted || res.offered == 0) return;
    _say(describeLoadedItems(res.offered, res.added));
  }

  /// Files shared from another app land on the ramp: show it.
  void _onShared(int count) {
    if (!mounted) return;
    setState(() => _index = 0);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(count == 1 ? '1 file loaded. Pick a device to send it.' : '$count files loaded. Pick a device to send them.'),
      ));
  }

  /// A trusted device sent files: they are on their way, no prompt.
  void _onAutoAccepted(Transfer t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Receiving from ${t.peer.name}, a paired device.'),
        action: SnackBarAction(label: 'VIEW', onPressed: () => openTransit(context, widget.hub, t)),
      ));
  }

  /// Another device asked to pair: show the code over whatever is open.
  Future<void> _onPairAsked(PairState state) async {
    if (!mounted) return;
    final paired = await showPairDialog(context, widget.hub, state);
    if (paired && mounted) _say('Paired with ${state.peer.name}.');
  }

  /// Puts the accept prompt over whatever screen is open when files arrive,
  /// one offer at a time.
  void _onHub() {
    if (_asking) return;
    final next = widget.hub.offers.where((o) => !_asked.contains(o.id)).firstOrNull;
    if (next == null) return;
    _asked.add(next.id);
    _asking = true;
    // Not during the hub's notification: the dialog needs a fresh frame.
    Future.microtask(() async {
      if (!mounted) return;
      final t = await showOfferDialog(context, widget.hub, next);
      _asking = false;
      if (t != null && mounted) await openTransit(context, widget.hub, t);
      _onHub();
    });
  }

  Widget _screen() {
    final hub = widget.hub;
    return switch (_index) {
      0 => OnRampScreen(lan: hub.lan, hub: hub),
      1 => ExitScreen(lan: hub.lan, hub: hub, hotspot: widget.hotspot),
      2 => LogbookScreen(logbook: hub.logbook, hub: hub, lan: hub.lan),
      _ => SettingsScreen(lan: hub.lan, settings: hub.settings, updates: widget.updates),
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;

    final screen = AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOut,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(begin: const Offset(0.02, 0), end: Offset.zero)
              .animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_index), child: _screen()),
    );
    Widget body = Column(
      children: [
        UpdateBanner(
          controller: widget.updates,
          onOpen: () => setState(() => _index = _settingsTab),
        ),
        Expanded(child: screen),
      ],
    );
    if (_desktop) {
      body = DropTarget(
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: _onDrop,
        child: Stack(
          children: [
            body,
            if (_dragging) const Positioned.fill(child: _DropOverlay()),
          ],
        ),
      );
    }

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _Rail(
              tabs: _tabs,
              index: _index,
              onSelect: (i) => setState(() => _index = i),
            ),
            Container(width: 1, color: p.line),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: _BottomBar(
        tabs: _tabs,
        index: _index,
        onSelect: (i) => setState(() => _index = i),
      ),
    );
  }
}

/// Shown while files hover over the window: an on-ramp merge sign.
class _DropOverlay extends StatelessWidget {
  const _DropOverlay();

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return IgnorePointer(
      child: Container(
        color: p.base.withValues(alpha: 0.88),
        padding: const EdgeInsets.all(28),
        child: CustomPaint(
          painter: _DashedFrame(color: p.accent),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('DROP TO LOAD', style: HlText.sign.copyWith(fontSize: 44, color: p.accent)),
                const SizedBox(height: 8),
                Text(
                  'Files and folders join the on-ramp.',
                  style: TextStyle(color: p.text, fontSize: 15),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A rectangle drawn in lane-marking dashes.
class _DashedFrame extends CustomPainter {
  _DashedFrame({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 4;
    const dash = 22.0, gap = 14.0;
    void line(Offset a, Offset b) {
      final length = (b - a).distance;
      final dir = (b - a) / length;
      for (var d = 0.0; d < length; d += dash + gap) {
        final end = d + dash > length ? length : d + dash;
        canvas.drawLine(a + dir * d, a + dir * end, paint);
      }
    }

    final r = Offset.zero & size;
    line(r.topLeft, r.topRight);
    line(r.topRight, r.bottomRight);
    line(r.bottomRight, r.bottomLeft);
    line(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(_DashedFrame old) => old.color != color;
}

class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const LaneHMark(size: 26),
        const SizedBox(width: 10),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'HYPERLANE',
              style: HlText.plate.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: 2.5,
                color: p.text,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({required this.tabs, required this.index, required this.onSelect});

  final List<String> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: 220,
      color: p.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 28, 20, 32),
              child: _Wordmark(),
            ),
            for (var i = 0; i < tabs.length; i++)
              _RailTab(
                number: i + 1,
                label: tabs[i],
                active: i == index,
                onTap: () => onSelect(i),
              ),
          ],
        ),
      ),
    );
  }
}

class _RailTab extends StatefulWidget {
  const _RailTab({
    required this.number,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final int number;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_RailTab> createState() => _RailTabState();
}

class _RailTabState extends State<_RailTab> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Semantics(
      button: true,
      selected: widget.active,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: widget.active || _hover ? p.raised : Colors.transparent,
              border: Border(
                left: BorderSide(
                  color: widget.active ? p.accent : Colors.transparent,
                  width: 4,
                ),
              ),
            ),
            child: Row(
              children: [
                CodeTag(
                  widget.number.toString().padLeft(2, '0'),
                  inverted: widget.active,
                  size: 28,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    widget.label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HlText.plate.copyWith(
                      fontSize: 16,
                      color: widget.active ? p.text : p.muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.tabs, required this.index, required this.onSelect});

  final List<String> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.line)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (var i = 0; i < tabs.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == index,
                  label: tabs[i],
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelect(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      height: 62,
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: i == index ? p.accent : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            (i + 1).toString().padLeft(2, '0'),
                            style: HlText.mono.copyWith(
                              fontSize: 11,
                              color: i == index ? p.accent : p.muted,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            tabs[i].toUpperCase(),
                            style: HlText.plate.copyWith(
                              fontSize: 14,
                              color: i == index ? p.text : p.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/android_glue.dart';
import '../../services/hotspot_service.dart';
import '../../services/web_lane.dart';
import '../../services/launch_paths.dart';
import '../../services/notifications.dart';
import '../../services/transfer_hub.dart';
import '../../update/update_controller.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/drop_router.dart';
import '../widgets/offer_dialog.dart';
import '../widgets/pair_dialog.dart';
import 'exit_screen.dart';
import 'logbook_screen.dart';
import 'onramp_screen.dart';
import 'settings_screen.dart';
import 'transit_screen.dart';
import 'updates_section.dart';
import '../widgets/pressable.dart';

/// Top-level navigation: four numbered words, Pass, Catch, Log and Settings.
///
/// Wide windows get a left rail closed by a single rule; phones get a bar of
/// the same four words along the bottom. The active one is simply blue.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.hub,
    required this.updates,
    this.android,
    this.hotspot,
    this.web,
    this.initialPaths = const [],
  });

  final TransferHub hub;
  final UpdateController updates;

  /// "Share to Hyperlane" arrives through it on Android.
  final AndroidGlue? android;

  /// Local-only hotspot control (Android only).
  final HotspotService? hotspot;

  /// The page for browsers (No app needed).
  final WebLane? web;

  /// File or folder paths passed when the app was started.
  final List<String> initialPaths;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  static const _tabs = ['Pass', 'Catch', 'Log', 'Settings'];
  static const _settingsTab = 3;

  int _index = 0;

  /// Offers already shown, so each one is asked about once.
  final _asked = <String>{};
  bool _asking = false;
  StreamSubscription<int>? _shares;
  StreamSubscription<Transfer>? _auto;
  StreamSubscription<PairState>? _pairs;
  AppLifecycleListener? _lifecycle;

  final _router = DropRouter.instance;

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

  void _onDragEntered(DropEventDetails details) {
    if (_index != 0) setState(() => _index = 0);
    _router.move(details.globalPosition);
  }

  /// Files and folders dropped on the window go into your hand. Dropped
  /// straight onto a device row, they are passed to it at once.
  Future<void> _onDrop(DropDoneDetails details) async {
    final target = _router.deviceAt(details.globalPosition);
    _router.end();
    setState(() => _index = 0);
    final hub = widget.hub;
    final res = await loadPathsOntoRamp(
      hub,
      [for (final item in details.files) item.path],
    );
    if (!mounted || res.offered == 0) return;
    final device = target == null
        ? null
        : hub.lan.devices.where((d) => dropIdOf(d) == target).firstOrNull;
    if (device == null || hub.ramp.isEmpty) {
      _say(describeLoadedItems(res.offered, res.added));
      return;
    }
    if (device.outdated) {
      _say('${device.info.name} runs an older Hyperlane. Update it to pass to it.');
      return;
    }
    try {
      final t = hub.send(device);
      await openTransit(context, hub, t);
    } catch (e) {
      if (mounted) _say('Could not pass to ${device.info.name}: $e');
    }
  }

  /// Files shared from another app land on the ramp: show it.
  void _onShared(int count) {
    if (!mounted) return;
    setState(() => _index = 0);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(count == 1 ? '1 file in your hand. Pick a device to pass it.' : '$count files in your hand. Pick a device to pass them.'),
      ));
  }

  /// A trusted device sent files: they are on their way, no prompt.
  void _onAutoAccepted(Transfer t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Catching from ${t.peer.name}, a paired device.'),
        action: SnackBarAction(label: 'Watch', onPressed: () => openTransit(context, widget.hub, t)),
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
      0 => OnRampScreen(lan: hub.lan, hub: hub, web: widget.web),
      1 => ExitScreen(lan: hub.lan, hub: hub, hotspot: widget.hotspot, web: widget.web),
      2 => LogbookScreen(logbook: hub.logbook, hub: hub, lan: hub.lan),
      _ => SettingsScreen(lan: hub.lan, settings: hub.settings, updates: widget.updates),
    };
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final screen = AnimatedSwitcher(
      duration: Duration(milliseconds: still ? 0 : 220),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_index), child: _screen()),
    );
    Widget body = Column(
      children: [
        if (!wide) _PhoneHeader(hub: widget.hub),
        UpdateBanner(
          controller: widget.updates,
          onOpen: () => setState(() => _index = _settingsTab),
        ),
        Expanded(child: screen),
      ],
    );
    if (_desktop) {
      body = DropTarget(
        onDragEntered: _onDragEntered,
        onDragUpdated: (d) => _router.move(d.globalPosition),
        onDragExited: (_) => _router.end(),
        onDragDone: _onDrop,
        child: Column(
          children: [
            _DropBanner(router: _router, hub: widget.hub),
            Expanded(child: body),
          ],
        ),
      );
    }

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _Rail(
              hub: widget.hub,
              tabs: _tabs,
              index: _index,
              onSelect: (i) => setState(() => _index = i),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    return Scaffold(
      body: SafeArea(bottom: false, child: body),
      bottomNavigationBar: _BottomBar(
        tabs: _tabs,
        index: _index,
        onSelect: (i) => setState(() => _index = i),
      ),
    );
  }
}

/// A blue strip across the top while files are dragged over the window. It
/// says where they will go: onto the device under the pointer, or into your
/// hand when the pointer is anywhere else.
class _DropBanner extends StatelessWidget {
  const _DropBanner({required this.router, required this.hub});

  final DropRouter router;
  final TransferHub hub;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: router,
      builder: (context, _) {
        final p = HlPalette.of(context);
        final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
        final hover = router.hover;
        final name = hover == null
            ? null
            : hub.lan.devices.where((d) => dropIdOf(d) == hover).firstOrNull?.info.name;
        final text = name != null
            ? 'Let go to pass to $name'
            : 'Let go to hold them, or move onto a device to pass them straight away';
        return IgnorePointer(
          child: AnimatedContainer(
            duration: Duration(milliseconds: still ? 0 : 180),
            curve: Curves.easeOutCubic,
            height: router.dragging ? 44 : 0,
            color: p.accent,
            padding: const EdgeInsets.symmetric(horizontal: 48),
            alignment: Alignment.centerLeft,
            child: router.dragging
                ? Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.onAccent, fontSize: 15, fontWeight: FontWeight.w600),
                  )
                : null,
          ),
        );
      },
    );
  }
}

/// The lowercase name of the app, set in the body face.
class _Wordmark extends StatelessWidget {
  const _Wordmark({this.size = 22});

  final double size;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Text(
      'hyperlane',
      maxLines: 1,
      style: TextStyle(
        fontFamily: HlFonts.display,
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -size * 0.02,
        color: p.text,
      ),
    );
  }
}

/// Phones: the wordmark on the left and the name others see on the right.
class _PhoneHeader extends StatelessWidget {
  const _PhoneHeader({required this.hub});

  final TransferHub hub;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub.lan,
      builder: (context, _) {
        final p = HlPalette.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              const _Wordmark(size: 18),
              const SizedBox(width: 16),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'You are '),
                    TextSpan(
                      text: hub.lan.identity.name,
                      style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
                    ),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.hub,
    required this.tabs,
    required this.index,
    required this.onSelect,
  });

  final TransferHub hub;
  final List<String> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = HlPalette.of(context);
    return Container(
      width: 220,
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: p.rule)),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 36, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(alignment: Alignment.centerLeft, child: _Wordmark()),
              const SizedBox(height: 48),
              for (var i = 0; i < tabs.length; i++)
                _RailTab(
                  number: i + 1,
                  label: tabs[i],
                  active: i == index,
                  onTap: () => onSelect(i),
                ),
              const Spacer(),
              ListenableBuilder(
                listenable: hub.lan,
                builder: (context, _) {
                  final lan = hub.lan;
                  final where = lan.addresses.isEmpty
                      ? 'Not on a network'
                      : '${lan.addresses.first.address}:${lan.port}';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Others see you as', style: TextStyle(color: p.muted, fontSize: 13)),
                      const SizedBox(height: 6),
                      Text(
                        lan.identity.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: p.text, fontSize: 17, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(where, style: HlText.mono.copyWith(fontSize: 11, color: p.muted)),
                    ],
                  );
                },
              ),
            ],
          ),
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
    final active = widget.active;
    final color = active ? p.accent : p.text;
    return Semantics(
      button: true,
      selected: active,
      label: widget.label,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Pressable(
          onTap: widget.onTap,
          child: SizedBox(
            height: 40,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: 28,
                  child: Text(
                    widget.number.toString().padLeft(2, '0'),
                    style: HlText.mono.copyWith(fontSize: 11, color: active ? p.accent : p.muted),
                  ),
                ),
                Expanded(
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 150),
                    style: TextStyle(
                      fontFamily: HlFonts.body,
                      fontSize: 17,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      color: color,
                      decoration: _hover && !active ? TextDecoration.underline : TextDecoration.none,
                      decorationColor: p.text,
                    ),
                    child: Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis),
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
        color: p.base,
        border: Border(top: BorderSide(color: p.rule)),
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
                  excludeSemantics: true,
                  child: Pressable(
                    onTap: () => onSelect(i),
                    child: SizedBox(
                      height: 58,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            (i + 1).toString().padLeft(2, '0'),
                            style: HlText.mono.copyWith(
                              fontSize: 10,
                              color: i == index ? p.accent : p.muted,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              tabs[i],
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              softWrap: false,
                              style: TextStyle(
                                fontFamily: HlFonts.body,
                                fontSize: 14,
                                fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                                color: i == index ? p.accent : p.text,
                              ),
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

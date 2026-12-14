import 'package:material_ui/material_ui.dart';

import 'dart:async';

import '../../services/android_glue.dart';
import '../../services/transfer_hub.dart';
import '../../update/update_controller.dart';
import '../theme/palette.dart';
import '../theme/theme.dart';
import '../widgets/lane_h_mark.dart';
import '../widgets/markers.dart';
import '../widgets/offer_dialog.dart';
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
  const HomeShell({super.key, required this.hub, required this.updates, this.android});

  final TransferHub hub;
  final UpdateController updates;

  /// "Share to Hyperlane" arrives through it on Android.
  final AndroidGlue? android;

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

  @override
  void initState() {
    super.initState();
    widget.hub.addListener(_onHub);
    _shares = widget.android?.shared.listen(_onShared);
  }

  @override
  void dispose() {
    widget.hub.removeListener(_onHub);
    _shares?.cancel();
    super.dispose();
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
      1 => ExitScreen(lan: hub.lan, hub: hub),
      2 => LogbookScreen(logbook: hub.logbook),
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
    final body = Column(
      children: [
        UpdateBanner(
          controller: widget.updates,
          onOpen: () => setState(() => _index = _settingsTab),
        ),
        Expanded(child: screen),
      ],
    );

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

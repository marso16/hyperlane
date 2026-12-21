import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'services/android_glue.dart';
import 'services/device_traits.dart';
import 'services/hotspot_service.dart';
import 'services/lan_service.dart';
import 'services/logbook.dart';
import 'services/settings_store.dart';
import 'services/transfer_hub.dart';
import 'services/web_lane.dart';
import 'ui/screens/home_shell.dart';
import 'ui/theme/palette.dart';
import 'ui/theme/theme.dart';
import 'update/update_controller.dart';

class HyperlaneApp extends StatefulWidget {
  const HyperlaneApp({super.key, this.updates, this.hub, this.initialPaths = const []});

  /// Injectable for tests; the app creates its own otherwise. An injected
  /// [hub] brings its own LAN service, settings and logbook, which the app
  /// then neither starts nor disposes.
  final UpdateController? updates;
  final TransferHub? hub;

  /// File or folder paths passed on the command line (for example Explorer's
  /// "Send with Hyperlane" or a Linux `.desktop` launch).
  final List<String> initialPaths;

  @override
  State<HyperlaneApp> createState() => _HyperlaneAppState();
}

class _HyperlaneAppState extends State<HyperlaneApp> {
  late final UpdateController _updates = widget.updates ?? UpdateController();
  late final TransferHub _hub =
      widget.hub ?? TransferHub(lan: LanService(), settings: SettingsStore(), logbook: Logbook());

  late final AndroidGlue _android = AndroidGlue(_hub, enabled: _owned ? null : false);
  late final HotspotService _hotspot = HotspotService();
  late final WebLane _web = WebLane(_hub);

  bool get _owned => widget.hub == null;

  @override
  void initState() {
    super.initState();
    _updates.init();
    if (_owned) _start();
  }

  Future<void> _start() async {
    await _hub.settings.load();
    unawaited(_android.start());
    await Future.wait([_hub.logbook.load(), _hub.lan.start(name: _hub.settings.deviceName)]);
  }

  @override
  void dispose() {
    if (widget.updates == null) _updates.dispose();
    _android.dispose();
    _web.dispose();
    if (_owned) {
      _hub.dispose();
      _hub.lan.dispose();
      _hub.settings.dispose();
      _hub.logbook.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _hub.settings,
      builder: (context, _) => MaterialApp(
        title: 'Hyperlane',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(HlPalette.light, Brightness.light),
        darkTheme: buildTheme(HlPalette.dark, Brightness.dark),
        themeMode: _hub.settings.themeMode,
        // TVs may hide the screen's edges: keep everything inside the
        // safe area Android TV asks for (about 5% on each side).
        builder: DeviceTraits.tv
            ? (context, child) => ColoredBox(
                color: HlPalette.of(context).base,
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 27), child: child),
              )
            : null,
        home: HomeShell(
          hub: _hub,
          updates: _updates,
          android: _android,
          hotspot: _hotspot,
          web: _web,
          initialPaths: widget.initialPaths,
        ),
      ),
    );
  }
}

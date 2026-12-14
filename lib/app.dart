import 'package:material_ui/material_ui.dart';

import 'ui/screens/home_shell.dart';
import 'update/update_controller.dart';
import 'ui/theme/palette.dart';
import 'ui/theme/theme.dart';

class HyperlaneApp extends StatefulWidget {
  const HyperlaneApp({super.key, this.updates});

  /// Injectable for tests; the app creates its own otherwise.
  final UpdateController? updates;

  @override
  State<HyperlaneApp> createState() => _HyperlaneAppState();
}

class _HyperlaneAppState extends State<HyperlaneApp> {
  // Asphalt (dark) is the default look. Persisted in M3 with the other settings.
  ThemeMode _mode = ThemeMode.dark;
  late final UpdateController _updates = widget.updates ?? UpdateController();

  @override
  void initState() {
    super.initState();
    _updates.init();
  }

  @override
  void dispose() {
    if (widget.updates == null) _updates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hyperlane',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(HlPalette.light, Brightness.light),
      darkTheme: buildTheme(HlPalette.dark, Brightness.dark),
      themeMode: _mode,
      home: HomeShell(
        themeMode: _mode,
        onThemeMode: (m) => setState(() => _mode = m),
        updates: _updates,
      ),
    );
  }
}

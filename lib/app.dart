import 'package:material_ui/material_ui.dart';

import 'ui/screens/home_shell.dart';
import 'ui/theme/palette.dart';
import 'ui/theme/theme.dart';

class HyperlaneApp extends StatefulWidget {
  const HyperlaneApp({super.key});

  @override
  State<HyperlaneApp> createState() => _HyperlaneAppState();
}

class _HyperlaneAppState extends State<HyperlaneApp> {
  // Asphalt (dark) is the default look. Persisted in M3 with the other settings.
  ThemeMode _mode = ThemeMode.dark;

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
      ),
    );
  }
}

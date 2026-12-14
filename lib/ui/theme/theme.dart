import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// Font families bundled in assets/fonts.
abstract final class HlFonts {
  static const display = 'BarlowCondensed';
  static const body = 'Barlow';
  static const mono = 'JetBrainsMono';
}

/// Text styles shared across the app.
abstract final class HlText {
  /// Big sign lettering: screen titles and the speed readout.
  static const sign = TextStyle(
    fontFamily: HlFonts.display,
    fontWeight: FontWeight.w700,
    fontSize: 40,
    height: 1.0,
    letterSpacing: 0.5,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Condensed caps for labels on plates and tabs.
  static const plate = TextStyle(
    fontFamily: HlFonts.display,
    fontWeight: FontWeight.w600,
    fontSize: 18,
    height: 1.1,
    letterSpacing: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Small condensed caps for section headers.
  static const marker = TextStyle(
    fontFamily: HlFonts.display,
    fontWeight: FontWeight.w600,
    fontSize: 13,
    letterSpacing: 2.0,
  );

  /// Technical values: IP, port, sizes, hashes.
  static const mono = TextStyle(
    fontFamily: HlFonts.mono,
    fontSize: 13,
    fontFeatures: [FontFeature.tabularFigures()],
  );
}

/// Builds the app theme. Material is used only as plumbing: every visible
/// color, shape and font comes from [HlPalette] and [HlText].
ThemeData buildTheme(HlPalette p, Brightness brightness) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent,
    onSecondary: p.onAccent,
    error: p.error,
    onError: p.text,
    surface: p.base,
    onSurface: p.text,
  );

  const squareish = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(3)),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.base,
    fontFamily: HlFonts.body,
    splashFactory: NoSplash.splashFactory,
    highlightColor: p.raised,
    hoverColor: p.raised.withValues(alpha: 0.6),
    focusColor: p.raised,
    dividerColor: p.line,
    textTheme: const TextTheme().apply(
      bodyColor: p.text,
      displayColor: p.text,
      fontFamily: HlFonts.body,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.accent,
      selectionColor: p.accent.withValues(alpha: 0.35),
      selectionHandleColor: p.accent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      shape: squareish,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: p.text,
      contentTextStyle: TextStyle(color: p.base, fontFamily: HlFonts.body),
      shape: squareish,
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.text,
        borderRadius: const BorderRadius.all(Radius.circular(2)),
      ),
      textStyle: TextStyle(color: p.base, fontFamily: HlFonts.body),
    ),
    extensions: [p],
  );
}

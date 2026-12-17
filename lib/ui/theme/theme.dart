import 'package:material_ui/material_ui.dart';

import 'palette.dart';

/// Font families bundled in assets/fonts.
abstract final class HlFonts {
  static const display = 'InstrumentSans';
  static const body = 'InstrumentSans';
  static const mono = 'JetBrainsMono';
}

/// Text styles shared across the app.
///
/// 2.0 sets everything in one family, Instrument Sans, in sentence case. Size
/// and weight make the hierarchy; large numbers are tracked tight, like
/// printed timetables, and always use tabular figures so they don't jitter.
abstract final class HlText {
  /// A large number or headline at [size]: tight tracking that grows with
  /// the size.
  static TextStyle display(double size, {FontWeight weight = FontWeight.w600}) => TextStyle(
        fontFamily: HlFonts.display,
        fontWeight: weight,
        fontSize: size,
        height: 0.95,
        letterSpacing: -size * 0.045,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  /// Screen titles ("Around you").
  static const sign = TextStyle(
    fontFamily: HlFonts.display,
    fontWeight: FontWeight.w600,
    fontSize: 40,
    height: 1.0,
    letterSpacing: -1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Names and button labels.
  static const plate = TextStyle(
    fontFamily: HlFonts.display,
    fontWeight: FontWeight.w600,
    fontSize: 16,
    height: 1.15,
    letterSpacing: -0.1,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Small labels above values and section names ("In your hand").
  static const marker = TextStyle(
    fontFamily: HlFonts.body,
    fontWeight: FontWeight.w500,
    fontSize: 13,
    height: 1.2,
  );

  /// Technical values: IP, port, sizes, hashes, row numbers.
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

  const squareish = RoundedRectangleBorder();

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
      decoration: BoxDecoration(color: p.text),
      textStyle: TextStyle(color: p.base, fontFamily: HlFonts.body),
    ),
    extensions: [p],
  );
}

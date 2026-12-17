import 'package:material_ui/material_ui.dart';

/// The Hyperlane colour set (2.0, "Pass"): paper and ink, ruled with hairlines,
/// and a single ultramarine accent.
@immutable
class HlPalette extends ThemeExtension<HlPalette> {
  const HlPalette({
    required this.base,
    required this.surface,
    required this.raised,
    required this.accent,
    required this.onAccent,
    required this.text,
    required this.muted,
    required this.line,
    required this.rule,
    required this.success,
    required this.error,
  });

  /// Screen background (paper / ink).
  final Color base;

  /// Panels and lists sitting on the base.
  final Color surface;

  /// Pressed or highlighted surfaces.
  final Color raised;

  /// Ultramarine: the only accent colour in the app.
  final Color accent;

  /// Text drawn on top of the accent.
  final Color onAccent;

  /// Main text (ink on paper, paper on ink).
  final Color text;

  /// Secondary text and inactive markings.
  final Color muted;

  /// Soft separators between rows.
  final Color line;

  /// Strong one-pixel rules: under titles, around the main sections and
  /// outlined buttons. Always the text colour.
  final Color rule;

  /// Finished transfers.
  final Color success;

  /// Failures.
  final Color error;

  /// Fixed colours for things that must look the same in both themes, such
  /// as QR codes and the camera screens.
  static const signWhite = Color(0xFFF2F1EC);
  static const asphalt = Color(0xFF101010);

  /// The accent in the light theme; incoming offers fill the screen with it.
  static const ultramarine = Color(0xFF2433FF);

  static const dark = HlPalette(
    base: Color(0xFF0E0E10),
    surface: Color(0xFF18181B),
    raised: Color(0xFF242428),
    accent: Color(0xFF5B66FF),
    onAccent: Color(0xFFFFFFFF),
    text: Color(0xFFEDEBE4),
    muted: Color(0xFF9A978E),
    line: Color(0xFF2E2E33),
    rule: Color(0xFFEDEBE4),
    success: Color(0xFF3DCB86),
    error: Color(0xFFFF6B5E),
  );

  static const light = HlPalette(
    base: Color(0xFFF2F1EC),
    surface: Color(0xFFE9E7E0),
    raised: Color(0xFFDCDAD2),
    accent: ultramarine,
    onAccent: Color(0xFFFFFFFF),
    text: Color(0xFF101010),
    muted: Color(0xFF66655F),
    line: Color(0xFFC9C6BC),
    rule: Color(0xFF101010),
    success: Color(0xFF1E7A4C),
    error: Color(0xFFC8261B),
  );

  static HlPalette of(BuildContext context) =>
      Theme.of(context).extension<HlPalette>()!;

  @override
  HlPalette copyWith({
    Color? base,
    Color? surface,
    Color? raised,
    Color? accent,
    Color? onAccent,
    Color? text,
    Color? muted,
    Color? line,
    Color? rule,
    Color? success,
    Color? error,
  }) {
    return HlPalette(
      base: base ?? this.base,
      surface: surface ?? this.surface,
      raised: raised ?? this.raised,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      line: line ?? this.line,
      rule: rule ?? this.rule,
      success: success ?? this.success,
      error: error ?? this.error,
    );
  }

  @override
  HlPalette lerp(HlPalette? other, double t) {
    if (other == null) return this;
    return HlPalette(
      base: Color.lerp(base, other.base, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      line: Color.lerp(line, other.line, t)!,
      rule: Color.lerp(rule, other.rule, t)!,
      success: Color.lerp(success, other.success, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

import 'package:material_ui/material_ui.dart';

/// The Hyperlane color set: asphalt, concrete and a single lane-amber accent.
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
    required this.success,
    required this.error,
  });

  /// Screen background (asphalt / concrete).
  final Color base;

  /// Panels and lists sitting on the base.
  final Color surface;

  /// Pressed or highlighted surfaces.
  final Color raised;

  /// Lane amber: the only accent color in the app.
  final Color accent;

  /// Text drawn on top of the accent.
  final Color onAccent;

  /// Main text (sign white / ink).
  final Color text;

  /// Secondary text and inactive markings.
  final Color muted;

  /// Lane markings, separators and outlines.
  final Color line;

  /// Signal green for finished transfers.
  final Color success;

  /// Stop red for failures.
  final Color error;

  /// Fixed colors for things that must look the same in both themes, such
  /// as QR codes.
  static const signWhite = Color(0xFFF2F2EE);
  static const asphalt = Color(0xFF16181B);

  static const dark = HlPalette(
    base: Color(0xFF16181B),
    surface: Color(0xFF202328),
    raised: Color(0xFF2A2E34),
    accent: Color(0xFFFFB000),
    onAccent: Color(0xFF16181B),
    text: Color(0xFFF2F2EE),
    muted: Color(0xFF8B9097),
    line: Color(0xFF3A3F46),
    success: Color(0xFF2FBF71),
    error: Color(0xFFE5484D),
  );

  static const light = HlPalette(
    base: Color(0xFFE9E7E2),
    surface: Color(0xFFF4F2ED),
    raised: Color(0xFFDCD9D2),
    accent: Color(0xFFC98A00),
    onAccent: Color(0xFF1B1C1E),
    text: Color(0xFF1B1C1E),
    muted: Color(0xFF6A6D72),
    line: Color(0xFFC4C0B8),
    success: Color(0xFF2FBF71),
    error: Color(0xFFE5484D),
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
      success: Color.lerp(success, other.success, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

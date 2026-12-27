import 'package:material_ui/material_ui.dart';

/// Platform-neutral dark studio palette mirroring AImation Studio Fluent 2 tokens.
@immutable
final class StudioTokens extends ThemeExtension<StudioTokens> {
  /// Creates a complete set of studio design tokens.
  const StudioTokens({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceRaised,
    required this.border,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentBright,
    required this.danger,
    required this.dangerSurface,
    required this.dangerBorder,
    required this.dangerText,
    required this.success,
    required this.warning,
    required this.depth,
    required this.depthSurface,
    required this.depthText,
    required this.hudGlass,
    required this.hudBorder,
  });

  /// Deepest screen canvas background (`#141416`).
  final Color canvas;

  /// Primary panel and card surface (`#1E1E20`).
  final Color surface;

  /// Elevated card, button, and metric tile surface (`#252528`).
  final Color surfaceElevated;

  /// Raised control surface for secondary actions (`#2C2C30`).
  final Color surfaceRaised;

  /// Standard 1px hairline border (`#36363B`).
  final Color border;

  /// Subtle divider and panel outline (`#2E2E33`).
  final Color borderSubtle;

  /// High-contrast primary foreground text (`#F4F4F6`).
  final Color textPrimary;

  /// Secondary label and metadata text (`#9CA3AF`).
  final Color textSecondary;

  /// Muted and disabled foreground text (`#71717A`).
  final Color textMuted;

  /// Primary Fluent studio blue accent (`#3B82F6`).
  final Color accent;

  /// Bright cyan-blue highlight for links and active values (`#4CC2FF`).
  final Color accentBright;

  /// Recording and error accent red (`#EF4444`).
  final Color danger;

  /// Tinted surface for danger banners and destructive actions (`#2A1B1E`).
  final Color dangerSurface;

  /// Border for danger banners and destructive actions (`#7F1D1D`).
  final Color dangerBorder;

  /// High-legibility foreground text on [dangerSurface] (`#FCA5A5`).
  final Color dangerText;

  /// Connected, healthy, and complete semantic green (`#22C55E`).
  final Color success;

  /// Offline, expiry, and caution semantic amber (`#F59E0B`).
  final Color warning;

  /// Depth stream (LiDAR or ToF) accent teal (`#14B8A6`).
  final Color depth;

  /// Depth pill surface teal (`#0F766E`).
  final Color depthSurface;

  /// Depth foreground text tint (`#5EEAD4`).
  final Color depthText;

  /// Translucent backdrop for HUD pills inside viewfinders (`0xB8141416`).
  final Color hudGlass;

  /// Hairline light border for HUD pills inside viewfinders (`0x24FFFFFF`).
  final Color hudBorder;

  /// Default dark studio token palette matching AImation Studio.
  static const StudioTokens dark = StudioTokens(
    canvas: Color(0xFF141416),
    surface: Color(0xFF1E1E20),
    surfaceElevated: Color(0xFF252528),
    surfaceRaised: Color(0xFF2C2C30),
    border: Color(0xFF36363B),
    borderSubtle: Color(0xFF2E2E33),
    textPrimary: Color(0xFFF4F4F6),
    textSecondary: Color(0xFF9CA3AF),
    textMuted: Color(0xFF71717A),
    accent: Color(0xFF3B82F6),
    accentBright: Color(0xFF4CC2FF),
    danger: Color(0xFFEF4444),
    dangerSurface: Color(0xFF2A1B1E),
    dangerBorder: Color(0xFF7F1D1D),
    dangerText: Color(0xFFFCA5A5),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    depth: Color(0xFF14B8A6),
    depthSurface: Color(0xFF0F766E),
    depthText: Color(0xFF5EEAD4),
    hudGlass: Color(0xB8141416),
    hudBorder: Color(0x24FFFFFF),
  );

  /// Returns the nearest [StudioTokens] from [context], falling back to [dark].
  static StudioTokens of(BuildContext context) {
    return Theme.of(context).extension<StudioTokens>() ?? StudioTokens.dark;
  }

  /// Builds a tabular monospace [TextStyle] defaulting to [textPrimary].
  TextStyle mono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return monoStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? textPrimary,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  @override
  StudioTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceRaised,
    Color? border,
    Color? borderSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentBright,
    Color? danger,
    Color? dangerSurface,
    Color? dangerBorder,
    Color? dangerText,
    Color? success,
    Color? warning,
    Color? depth,
    Color? depthSurface,
    Color? depthText,
    Color? hudGlass,
    Color? hudBorder,
  }) {
    return StudioTokens(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceRaised: surfaceRaised ?? this.surfaceRaised,
      border: border ?? this.border,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentBright: accentBright ?? this.accentBright,
      danger: danger ?? this.danger,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      dangerBorder: dangerBorder ?? this.dangerBorder,
      dangerText: dangerText ?? this.dangerText,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      depth: depth ?? this.depth,
      depthSurface: depthSurface ?? this.depthSurface,
      depthText: depthText ?? this.depthText,
      hudGlass: hudGlass ?? this.hudGlass,
      hudBorder: hudBorder ?? this.hudBorder,
    );
  }

  @override
  StudioTokens lerp(ThemeExtension<StudioTokens>? other, double t) {
    if (other is! StudioTokens) {
      return this;
    }
    return StudioTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentBright: Color.lerp(accentBright, other.accentBright, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSurface: Color.lerp(dangerSurface, other.dangerSurface, t)!,
      dangerBorder: Color.lerp(dangerBorder, other.dangerBorder, t)!,
      dangerText: Color.lerp(dangerText, other.dangerText, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      depth: Color.lerp(depth, other.depth, t)!,
      depthSurface: Color.lerp(depthSurface, other.depthSurface, t)!,
      depthText: Color.lerp(depthText, other.depthText, t)!,
      hudGlass: Color.lerp(hudGlass, other.hudGlass, t)!,
      hudBorder: Color.lerp(hudBorder, other.hudBorder, t)!,
    );
  }
}

/// Builds a tabular monospace [TextStyle] for telemetry, timers, and bitrates.
TextStyle monoStyle({
  double fontSize = 12,
  FontWeight fontWeight = FontWeight.w500,
  Color? color,
  double? height,
  double? letterSpacing,
}) {
  return TextStyle(
    fontFamily: 'monospace',
    fontSize: fontSize,
    fontWeight: fontWeight,
    color: color,
    height: height,
    letterSpacing: letterSpacing,
    fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  );
}

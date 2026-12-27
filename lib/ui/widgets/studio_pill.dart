import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

export 'studio_option_strip.dart';

/// Semantic color tone for [StudioPill].
enum StudioPillTone {
  /// Translucent viewfinder HUD glass badge.
  hud,

  /// Neutral elevated chip badge.
  neutral,

  /// Primary studio blue badge.
  accent,

  /// Connected or complete green badge.
  success,

  /// Offline or caution amber badge.
  warning,

  /// Recording or error red badge.
  danger,

  /// Depth stream (LiDAR or ToF) teal badge.
  depth,
}

/// Compact status or HUD badge with optional leading dot, icon, and mono text.
final class StudioPill extends StatelessWidget {
  /// Creates a pill displaying [label] in [tone].
  const StudioPill({
    super.key,
    required this.label,
    this.tone = StudioPillTone.hud,
    this.filled = false,
    this.dotColor,
    this.icon,
    this.monospace = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    this.borderRadius = 999,
    this.fontSize = 11,
  });

  /// Badge text label.
  final String label;

  /// Semantic palette tone for background, border, and text.
  final StudioPillTone tone;

  /// Uses a solid high-contrast background when true (for example, REC badge).
  final bool filled;

  /// Optional leading 7px status dot color.
  final Color? dotColor;

  /// Optional leading icon rendered when [dotColor] is not set.
  final IconData? icon;

  /// Uses tabular monospace typography when true.
  final bool monospace;

  /// Inner padding around badge content.
  final EdgeInsetsGeometry padding;

  /// Corner radius in logical pixels.
  final double borderRadius;

  /// Label font size in logical pixels.
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final (bg, border, fg) = _resolveColors(tokens);
    final weight = filled ? FontWeight.w700 : FontWeight.w600;
    final style = monospace
        ? tokens.mono(fontSize: fontSize, fontWeight: weight, color: fg)
        : TextStyle(fontSize: fontSize, fontWeight: weight, color: fg);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (dotColor case final dot?) ...<Widget>[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ] else if (icon case final iconData?) ...<Widget>[
            Icon(iconData, size: fontSize + 2, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
        ],
      ),
    );
  }

  (Color, Color, Color) _resolveColors(StudioTokens t) => switch (tone) {
    StudioPillTone.hud => (t.hudGlass, t.hudBorder, t.textPrimary),
    StudioPillTone.neutral => (t.surfaceElevated, t.border, t.textSecondary),
    StudioPillTone.accent =>
      filled
          ? (t.accent, t.accent, Colors.white)
          : (t.accent.withAlpha(0x2E), t.accent, t.accentBright),
    StudioPillTone.success =>
      filled
          ? (t.success, t.success, t.canvas)
          : (t.success.withAlpha(0x26), t.success.withAlpha(0x73), t.success),
    StudioPillTone.warning =>
      filled
          ? (t.warning, t.warning, t.canvas)
          : (t.warning.withAlpha(0x26), t.warning.withAlpha(0x73), t.warning),
    StudioPillTone.danger =>
      filled
          ? (t.danger, t.danger, Colors.white)
          : (t.dangerSurface, t.dangerBorder, t.dangerText),
    StudioPillTone.depth =>
      filled
          ? (t.depthSurface, t.depth.withAlpha(0x99), Colors.white)
          : (
              t.depthSurface.withAlpha(0x66),
              t.depth.withAlpha(0x88),
              t.depthText,
            ),
  };
}

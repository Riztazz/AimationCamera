import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

export 'studio_shutter_button.dart';

/// Visual hierarchy tone for [StudioActionButton].
enum StudioButtonTone {
  /// High-emphasis primary Fluent studio blue action.
  primary,

  /// Standard dark elevated studio action button.
  secondary,

  /// Destructive or disconnect red-tinted studio action.
  danger,

  /// Subtle blue-outlined accent action.
  accentOutline,
}

/// 48dp minimum touch-target action button supporting optional subtitle and icon.
final class StudioActionButton extends StatelessWidget {
  /// Creates a studio action button with [label] and [tone].
  const StudioActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.tone = StudioButtonTone.secondary,
    this.subtitle,
    this.subtitleMonospace = true,
    this.icon,
    this.trailing,
    this.minHeight = 48,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
  });

  /// Primary button label.
  final String label;

  /// Tap callback; null puts the button in its disabled state.
  final VoidCallback? onPressed;

  /// Semantic button tone.
  final StudioButtonTone tone;

  /// Optional secondary line beneath [label] (for example, host address).
  final String? subtitle;

  /// Uses tabular monospace typography for [subtitle] when true.
  final bool subtitleMonospace;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional trailing widget (for example, a chevron or arrow icon).
  final Widget? trailing;

  /// Minimum interactive height in logical pixels (defaults to 48dp).
  final double minHeight;

  /// Inner padding around button content.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final enabled = onPressed != null;
    final (bg, border, fg, subFg) = _colors(tokens, enabled);
    final aligned = subtitle != null || trailing != null;
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: aligned ? TextAlign.left : TextAlign.center,
      style: TextStyle(
        fontSize: 13,
        fontWeight: tone == StudioButtonTone.primary
            ? FontWeight.w600
            : FontWeight.w500,
        color: fg,
      ),
    );
    final Widget body = subtitle == null
        ? labelText
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              labelText,
              const SizedBox(height: 2),
              Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: subtitleMonospace
                    ? tokens.mono(fontSize: 10, color: subFg)
                    : TextStyle(fontSize: 11, color: subFg),
              ),
            ],
          );

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight, minWidth: 48),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Padding(
              padding: padding,
              child: Row(
                mainAxisAlignment: aligned
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: <Widget>[
                  if (icon case final iconData?) ...<Widget>[
                    Icon(iconData, size: 17, color: fg),
                    const SizedBox(width: 8),
                  ],
                  if (aligned) Expanded(child: body) else Flexible(child: body),
                  if (trailing case final tail?) ...<Widget>[
                    const SizedBox(width: 8),
                    tail,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  (Color, Color, Color, Color) _colors(StudioTokens t, bool enabled) {
    if (!enabled) {
      return (
        t.surfaceElevated.withAlpha(0x99),
        t.borderSubtle,
        t.textMuted,
        t.textMuted,
      );
    }
    return switch (tone) {
      StudioButtonTone.primary => (
        t.accent,
        t.accent,
        Colors.white,
        Colors.white.withAlpha(0xBF),
      ),
      StudioButtonTone.secondary => (
        t.surfaceElevated,
        t.border,
        t.textPrimary,
        t.textSecondary,
      ),
      StudioButtonTone.danger => (
        t.dangerSurface,
        t.dangerBorder,
        t.dangerText,
        t.dangerText.withAlpha(0xBF),
      ),
      StudioButtonTone.accentOutline => (
        t.accent.withAlpha(0x1A),
        t.accent,
        t.accentBright,
        t.textSecondary,
      ),
    };
  }
}

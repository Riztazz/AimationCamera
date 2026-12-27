import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// Rounded hairline-bordered card container in the dark studio palette.
final class StudioCard extends StatelessWidget {
  /// Creates a studio card around [child].
  const StudioCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.backgroundColor,
    this.borderColor,
    this.borderRadius = 12,
    this.onTap,
  });

  /// Content displayed inside the card.
  final Widget child;

  /// Inner padding applied around [child].
  final EdgeInsetsGeometry padding;

  /// Surface fill override; defaults to [StudioTokens.surface].
  final Color? backgroundColor;

  /// Hairline border override; defaults to [StudioTokens.borderSubtle].
  final Color? borderColor;

  /// Corner radius in logical pixels.
  final double borderRadius;

  /// Optional tap callback enabling ink feedback on the card.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final radius = BorderRadius.circular(borderRadius);
    final shape = RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(color: borderColor ?? tokens.borderSubtle),
    );
    final padded = Padding(padding: padding, child: child);

    return Material(
      color: backgroundColor ?? tokens.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? padded
          : InkWell(borderRadius: radius, onTap: onTap, child: padded),
    );
  }
}

/// Uppercase section header paired with a hairline-divided card container.
final class StudioSectionGroup extends StatelessWidget {
  /// Creates a titled section grouping [children] with hairline dividers.
  const StudioSectionGroup({
    super.key,
    required this.title,
    required this.children,
    this.trailing,
    this.backgroundColor,
    this.borderColor,
    this.borderRadius = 12,
    this.headerPadding = const EdgeInsets.symmetric(horizontal: 4),
  });

  /// Section label rendered in uppercase secondary typography.
  final String title;

  /// Rows placed inside the card container, separated by hairline dividers.
  final List<Widget> children;

  /// Optional right-aligned widget on the section header line.
  final Widget? trailing;

  /// Card fill override; defaults to [StudioTokens.surfaceElevated].
  final Color? backgroundColor;

  /// Card border override; defaults to [StudioTokens.border].
  final Color? borderColor;

  /// Card corner radius in logical pixels.
  final double borderRadius;

  /// Padding around the uppercase section header row.
  final EdgeInsetsGeometry headerPadding;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final divided = <Widget>[
      for (var i = 0; i < children.length; i++) ...<Widget>[
        if (i > 0) Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
        children[i],
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Padding(
          padding: headerPadding,
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
              if (trailing case final trailingWidget?) ...<Widget>[
                const SizedBox(width: 8),
                trailingWidget,
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        StudioCard(
          padding: EdgeInsets.zero,
          backgroundColor: backgroundColor ?? tokens.surfaceElevated,
          borderColor: borderColor ?? tokens.border,
          borderRadius: borderRadius,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: divided,
          ),
        ),
      ],
    );
  }
}

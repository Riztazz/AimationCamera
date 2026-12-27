import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// Platform-neutral screen scaffold with safe insets, clamped text scaling,
/// optional compact header, tablet centering, and optional bottom dock.
final class StudioScaffold extends StatelessWidget {
  /// Creates a studio screen scaffold wrapping [body].
  const StudioScaffold({
    super.key,
    required this.body,
    this.header,
    this.title,
    this.subtitle,
    this.actions,
    this.showBackButton = true,
    this.onBack,
    this.bottomDock,
    this.maxContentWidth = 560,
    this.padding = const EdgeInsets.all(12),
    this.backgroundColor,
    this.minTextScale = 1.0,
    this.maxTextScale = 1.35,
    this.resizeToAvoidBottomInset = true,
  });

  /// Primary screen content placed inside an [Expanded] region.
  final Widget body;

  /// Optional custom header widget rendered above [body].
  final Widget? header;

  /// Optional compact header title used when [header] is omitted.
  final String? title;

  /// Optional monospace subtitle rendered beneath [title].
  final String? subtitle;

  /// Optional trailing widgets in the compact header.
  final List<Widget>? actions;

  /// Shows a back button in the compact header when navigation can pop.
  final bool showBackButton;

  /// Optional custom back handler; defaults to `Navigator.maybePop`.
  final VoidCallback? onBack;

  /// Optional pinned bottom action dock rendered below [body].
  final Widget? bottomDock;

  /// Maximum content width for centering on tablets and desktop windows.
  final double? maxContentWidth;

  /// Outer padding inside the [SafeArea].
  final EdgeInsetsGeometry padding;

  /// Optional scaffold background override; defaults to [StudioTokens.canvas].
  final Color? backgroundColor;

  /// Lower clamp bound for [MediaQueryData.textScaler].
  final double minTextScale;

  /// Upper clamp bound for [MediaQueryData.textScaler].
  final double maxTextScale;

  /// Forwarded to [Scaffold.resizeToAvoidBottomInset].
  final bool resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final media = MediaQuery.of(context);
    final clampedScaler = media.textScaler.clamp(
      minScaleFactor: minTextScale,
      maxScaleFactor: maxTextScale,
    );

    final effectiveHeader =
        header ??
        (title != null ? _buildCompactHeader(context, tokens, title!) : null);

    Widget content = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (effectiveHeader != null) ...<Widget>[
            effectiveHeader,
            const SizedBox(height: 10),
          ],
          Expanded(child: body),
          if (bottomDock != null) ...<Widget>[
            const SizedBox(height: 10),
            bottomDock!,
          ],
        ],
      ),
    );

    if (maxContentWidth case final maxWidth?) {
      content = Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: content,
        ),
      );
    }

    return MediaQuery(
      data: media.copyWith(textScaler: clampedScaler),
      child: Scaffold(
        backgroundColor: backgroundColor ?? tokens.canvas,
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
        body: SafeArea(child: content),
      ),
    );
  }

  Widget _buildCompactHeader(
    BuildContext context,
    StudioTokens tokens,
    String titleText,
  ) {
    final canPop =
        onBack != null || (Navigator.maybeOf(context)?.canPop() ?? false);
    final showBack = showBackButton && canPop;

    return Row(
      children: <Widget>[
        if (showBack) ...<Widget>[
          SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: tokens.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: tokens.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onBack ?? () => Navigator.of(context).maybePop(),
                child: Tooltip(
                  message: 'Back',
                  child: Icon(
                    Icons.arrow_back,
                    size: 18,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                titleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              if (subtitle case final sub?)
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: tokens.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        if (actions case final actionList?) ...<Widget>[
          const SizedBox(width: 8),
          ...actionList,
        ],
      ],
    );
  }
}

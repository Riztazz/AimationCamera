import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// Semantic tone for [StudioStatusBanner].
enum StudioBannerTone {
  /// Camera failure, link refusal, or disconnect error.
  error,

  /// Caution, offline notice, or expiring certificate warning.
  warning,

  /// Active take upload or transfer progress banner.
  upload,

  /// Completed save or positive confirmation notice.
  success,
}

/// Accent-striped status banner supporting message, fix, progress, and action.
final class StudioStatusBanner extends StatelessWidget {
  /// Creates a status banner styled for [tone].
  const StudioStatusBanner({
    super.key,
    required this.tone,
    required this.title,
    this.message,
    this.fix,
    this.progress,
    this.showProgress = false,
    this.trailingLabel,
    this.actionLabel,
    this.onAction,
    this.actionKey,
  });

  /// Semantic tone selecting accent stripe, surface, border, and title colors.
  final StudioBannerTone tone;

  /// Short heading naming the state or failure.
  final String title;

  /// Optional plain-language description below [title].
  final String? message;

  /// Optional plain next step rendered in muted text below [message].
  final String? fix;

  /// Optional progress fraction (`0.0` to `1.0`); renders a determinate bar.
  final double? progress;

  /// Forces an indeterminate progress bar when [progress] is null.
  final bool showProgress;

  /// Optional right-aligned tabular monospace text on the title line.
  final String? trailingLabel;

  /// Optional label for the right-aligned action button.
  final String? actionLabel;

  /// Callback invoked when the optional action button is tapped.
  final VoidCallback? onAction;

  /// Optional widget key attached to the action button.
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final (stripe, bg, border, titleColor) = _resolveColors(tokens);
    final hasProgress = progress != null || showProgress;
    final hasAction = actionLabel != null && onAction != null;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(width: 3, color: stripe),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: titleColor,
                            ),
                          ),
                        ),
                        if (trailingLabel case final trailing?) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            trailing,
                            style: tokens.mono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: stripe,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (message case final body?) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        body,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ],
                    if (fix case final fixText?) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        fixText,
                        style: TextStyle(
                          fontSize: 12,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                    if (hasProgress) ...<Widget>[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          minHeight: 6,
                          value: progress,
                          color: stripe,
                          backgroundColor: tokens.canvas.withAlpha(0x88),
                        ),
                      ),
                    ],
                    if (hasAction) ...<Widget>[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: 44,
                            minWidth: 48,
                          ),
                          child: OutlinedButton(
                            key: actionKey,
                            onPressed: onAction,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              backgroundColor: tokens.canvas.withAlpha(0x66),
                              foregroundColor: tokens.textPrimary,
                              side: BorderSide(color: border),
                            ),
                            child: Text(actionLabel!),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  (Color, Color, Color, Color) _resolveColors(StudioTokens tokens) {
    return switch (tone) {
      StudioBannerTone.error => (
        tokens.danger,
        tokens.dangerSurface,
        tokens.dangerBorder,
        tokens.dangerText,
      ),
      StudioBannerTone.warning => (
        tokens.warning,
        tokens.warning.withAlpha(0x1F),
        tokens.warning.withAlpha(0x66),
        tokens.warning,
      ),
      StudioBannerTone.upload => (
        tokens.accent,
        tokens.accent.withAlpha(0x22),
        tokens.accent.withAlpha(0x80),
        tokens.textPrimary,
      ),
      StudioBannerTone.success => (
        tokens.success,
        tokens.success.withAlpha(0x1F),
        tokens.success.withAlpha(0x66),
        tokens.success,
      ),
    };
  }
}

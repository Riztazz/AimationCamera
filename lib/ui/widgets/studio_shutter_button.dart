import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// Circular cinema record/stop shutter button with outer ring and saving state.
final class StudioShutterButton extends StatelessWidget {
  /// Creates a circular shutter button reflecting [isRecording] and [isBusy].
  const StudioShutterButton({
    super.key,
    required this.isRecording,
    required this.onPressed,
    this.isBusy = false,
    this.size = 68,
    this.semanticLabel,
  });

  /// Renders the red stop square when true and the red record circle when false.
  final bool isRecording;

  /// Tap callback; disabled while [isBusy] is true or [onPressed] is null.
  final VoidCallback? onPressed;

  /// Shows a saving spinner inside the shutter frame when true.
  final bool isBusy;

  /// Outer diameter in logical pixels (defaults to 68dp).
  final double size;

  /// Optional accessibility label override.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final t = StudioTokens.of(context);
    final enabled = !isBusy && onPressed != null;
    final label =
        semanticLabel ??
        (isBusy ? 'Saving take' : (isRecording ? 'Stop recording' : 'Record'));
    final ring = enabled ? Colors.white.withAlpha(0xD9) : t.textMuted;
    final inner = size - 14;
    final side = isRecording ? inner * 0.52 : inner;
    final Widget content = isBusy
        ? SizedBox(
            width: inner * 0.5,
            height: inner * 0.5,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: t.textPrimary,
            ),
          )
        : AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            width: side,
            height: side,
            decoration: BoxDecoration(
              color: enabled ? t.danger : t.danger.withAlpha(0x66),
              borderRadius: BorderRadius.circular(isRecording ? 7 : inner / 2),
            ),
          );

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: SizedBox(
        width: size,
        height: size,
        child: Material(
          color: Colors.transparent,
          shape: CircleBorder(side: BorderSide(color: ring, width: 3)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: enabled ? onPressed : null,
            child: Center(child: content),
          ),
        ),
      ),
    );
  }
}

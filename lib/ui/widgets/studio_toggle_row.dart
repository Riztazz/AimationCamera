import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// 48dp+ touch-target switch row designed for [StudioSectionGroup].
final class StudioToggleRow extends StatelessWidget {
  /// Creates a toggle row with [title], optional [subtitle], and [value].
  const StudioToggleRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
  });

  /// Primary setting label.
  final String title;

  /// Optional secondary helper line beneath [title].
  final String? subtitle;

  /// Current boolean switch state.
  final bool value;

  /// Callback invoked when the row or switch is toggled; null disables input.
  final ValueChanged<bool>? onChanged;

  /// Inner padding around the row content.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final enabled = onChanged != null;

    return MergeSemantics(
      child: InkWell(
        onTap: enabled ? () => onChanged!(!value) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: padding,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: enabled
                              ? tokens.textPrimary
                              : tokens.textMuted,
                        ),
                      ),
                      if (subtitle case final sub?) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: TextStyle(
                            fontSize: 11,
                            color: enabled
                                ? tokens.textSecondary
                                : tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                ExcludeFocus(
                  child: Switch(value: value, onChanged: onChanged),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

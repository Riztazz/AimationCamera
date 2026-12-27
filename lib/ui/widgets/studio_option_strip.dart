import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';

/// Option descriptor for [StudioOptionStrip].
@immutable
final class StudioOptionItem<T> {
  /// Creates an option item pairing [value] with its display [label].
  const StudioOptionItem({
    required this.value,
    required this.label,
    this.key,
    this.enabled = true,
  });

  /// Underlying value passed to [StudioOptionStrip.onSelected].
  final T value;

  /// Short chip display label.
  final String label;

  /// Optional widget key attached to this chip.
  final Key? key;

  /// Whether this individual option can be tapped.
  final bool enabled;
}

/// Horizontal scrollable strip of compact selectable chips with 44-48dp targets.
final class StudioOptionStrip<T> extends StatelessWidget {
  /// Creates an option strip for [options] with [selected] highlighted.
  const StudioOptionStrip({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.label,
    this.monospace = true,
    this.enabled = true,
    this.minTargetHeight = 44,
  });

  /// Selectable options rendered left-to-right.
  final List<StudioOptionItem<T>> options;

  /// Currently selected option value, if any.
  final T? selected;

  /// Callback invoked when a chip is tapped; null disables all chips.
  final ValueChanged<T>? onSelected;

  /// Optional left-side label describing the option group.
  final String? label;

  /// Uses tabular monospace typography on chips when true.
  final bool monospace;

  /// Enables or disables the entire strip.
  final bool enabled;

  /// Minimum interactive tap height in logical pixels (44 to 48dp).
  final double minTargetHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final stripEnabled = enabled && onSelected != null;
    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < options.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 6),
            _buildChip(tokens, options[i], stripEnabled),
          ],
        ],
      ),
    );
    if (label == null) return chips;
    return Row(
      children: <Widget>[
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 84),
          child: Text(
            label!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: stripEnabled ? tokens.textSecondary : tokens.textMuted,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Align(alignment: Alignment.centerRight, child: chips),
        ),
      ],
    );
  }

  Widget _buildChip(
    StudioTokens t,
    StudioOptionItem<T> item,
    bool stripEnabled,
  ) {
    final active = item.value == selected;
    final canTap = stripEnabled && item.enabled;
    final bg = active
        ? t.accent.withAlpha(canTap ? 0x33 : 0x1A)
        : t.surfaceElevated;
    final border = active && canTap ? t.accent : t.border;
    final fg = !canTap
        ? t.textMuted
        : (active ? t.accentBright : t.textSecondary);
    final weight = active ? FontWeight.w600 : FontWeight.w500;
    final style = monospace
        ? t.mono(fontSize: 11, fontWeight: weight, color: fg)
        : TextStyle(fontSize: 11, fontWeight: weight, color: fg);

    return Semantics(
      button: true,
      selected: active,
      enabled: canTap,
      label: item.label,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minTargetHeight, minWidth: 44),
        child: Material(
          key: item.key,
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: canTap ? () => onSelected?.call(item.value) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Center(
                widthFactor: 1,
                child: Text(
                  item.label,
                  maxLines: 1,
                  softWrap: false,
                  style: style,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

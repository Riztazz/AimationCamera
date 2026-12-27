import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';
import 'studio_card.dart';

/// Single metric cell displayed inside [StudioTelemetryStrip].
@immutable
final class StudioTelemetryMetric {
  /// Creates a telemetry metric tile with uppercase [label] and tabular [value].
  const StudioTelemetryMetric({
    required this.label,
    required this.value,
    this.valueColor,
    this.key,
  });

  /// Short uppercase label shown above [value].
  final String label;

  /// Compact tabular monospace readout.
  final String value;

  /// Optional semantic value color; defaults to [StudioTokens.textPrimary].
  final Color? valueColor;

  /// Optional widget key attached to this metric tile.
  final Key? key;
}

/// Compact telemetry strip with a header status row and 4-column metric tiles.
final class StudioTelemetryStrip extends StatelessWidget {
  /// Creates a telemetry strip with [statusText] and [metrics].
  const StudioTelemetryStrip({
    super.key,
    required this.statusText,
    required this.metrics,
    this.statusDotColor,
    this.trailingText,
    this.footer,
  });

  /// Primary session status text on the left side of the header row.
  final String statusText;

  /// Telemetry metric tiles laid out evenly across a single horizontal row.
  final List<StudioTelemetryMetric> metrics;

  /// Optional status indicator dot color; defaults to [StudioTokens.success].
  final Color? statusDotColor;

  /// Optional right-aligned monospace summary (for example, codec profile).
  final String? trailingText;

  /// Optional footer widget rendered below the metric tile row.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final dot = statusDotColor ?? tokens.success;

    return StudioCard(
      padding: const EdgeInsets.all(10),
      backgroundColor: tokens.surface,
      borderColor: tokens.borderSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              if (trailingText case final trailing?) ...<Widget>[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    trailing,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: tokens.mono(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (metrics.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                for (var i = 0; i < metrics.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(child: _buildTile(tokens, metrics[i])),
                ],
              ],
            ),
          ],
          if (footer case final footerWidget?) ...<Widget>[
            const SizedBox(height: 8),
            footerWidget,
          ],
        ],
      ),
    );
  }

  Widget _buildTile(StudioTokens tokens, StudioTelemetryMetric metric) {
    return Container(
      key: metric.key,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            metric.label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              metric.value,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: tokens.mono(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: metric.valueColor ?? tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

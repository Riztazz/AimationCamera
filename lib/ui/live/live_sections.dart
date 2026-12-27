import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import '../theme/studio_tokens.dart';
import '../widgets/studio_telemetry_strip.dart';
import 'live_state.dart';

export 'live_aim_box.dart';
export 'live_banners.dart';

/// Compact Direction A telemetry strip below the viewfinder.
final class LiveTelemetrySection extends StatelessWidget {
  /// Creates the telemetry strip for [state].
  const LiveTelemetrySection({super.key, required this.state});

  /// Current Live screen state.
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final isOffline = state.mode == CaptureMode.offline;
    final statusText = isOffline
        ? 'Offline Recording (No PC)'
        : (state.isRecording
              ? 'Recording to ${state.pcName}'
              : 'Sending to ${state.pcName}');
    final dotColor = state.isRecording
        ? tokens.danger
        : (isOffline ? tokens.warning : tokens.success);

    final streamParts = <String>[
      if (state.sendCameraMatrix) 'K',
      if (state.sendImu) 'IMU',
      if (state.depthEnabled) 'D',
    ];
    final streamsValue = streamParts.isEmpty ? 'Video' : streamParts.join('+');
    final streamsColor = state.depthEnabled
        ? tokens.depthText
        : (streamParts.isEmpty ? tokens.textSecondary : tokens.success);

    final dropsWarn = state.droppedFrames > 0 || state.waitingSeconds >= 1.0;
    final dropsValue =
        '${state.droppedFrames} | ${state.waitingSeconds.toStringAsFixed(1)}s';

    final battery = state.batteryPercent;
    final batteryValue = '${battery ?? '--'}%${state.charging ? '+' : ''}';
    final batteryColor = battery != null && battery <= 20
        ? tokens.danger
        : (state.charging || (battery != null && battery >= 50)
              ? tokens.success
              : tokens.textPrimary);

    final thermalDanger =
        state.heatState == 'serious' ||
        state.heatState == 'critical' ||
        state.wifiState == 'lost';
    final thermalWarn =
        state.heatState == 'fair' || state.wifiState == 'reconnecting';
    final thermalColor = thermalDanger
        ? tokens.danger
        : (thermalWarn ? tokens.warning : tokens.textPrimary);

    return StudioTelemetryStrip(
      statusText: statusText,
      statusDotColor: dotColor,
      trailingText: 'H.264 High - 1s GOP',
      metrics: <StudioTelemetryMetric>[
        StudioTelemetryMetric(
          key: const Key('live.metric.streams'),
          label: 'Streams',
          value: streamsValue,
          valueColor: streamsColor,
        ),
        StudioTelemetryMetric(
          key: const Key('live.metric.drops'),
          label: 'Drops',
          value: dropsValue,
          valueColor: dropsWarn ? tokens.warning : tokens.textPrimary,
        ),
        StudioTelemetryMetric(
          key: const Key('live.metric.battery'),
          label: 'Battery',
          value: batteryValue,
          valueColor: batteryColor,
        ),
        StudioTelemetryMetric(
          key: const Key('live.metric.thermal'),
          label: 'Thermal',
          value: '${state.heatState} / ${state.wifiState}',
          valueColor: thermalColor,
        ),
      ],
      footer: _buildStreamFooter(tokens),
    );
  }

  Widget _buildStreamFooter(StudioTokens tokens) {
    final depthDetail = state.depthWidth > 0 && state.depthHeight > 0
        ? 'LiDAR ${state.depthWidth}x${state.depthHeight} ${state.activeDepthHz} Hz'
        : 'LiDAR ${state.activeDepthHz} Hz';
    final details = <String>[
      'Frame ${state.frameRateHz} /s',
      if (state.sendCameraMatrix) 'Matrix ${state.frameRateHz} /s',
      if (state.sendImu) 'IMU ${state.frameRateHz} /s',
      if (state.depthEnabled) depthDetail,
    ].join(' | ');
    return Text(
      details,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: tokens.mono(
        fontSize: 10,
        fontWeight: FontWeight.w400,
        color: tokens.textSecondary,
      ),
    );
  }
}

/// Compact 44dp capability toggle pill used by offline Live controls.
final class LiveTogglePill extends StatelessWidget {
  /// Creates a toggle pill with [label], [icon], and active colors.
  const LiveTogglePill({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.activeFill,
    required this.activeBorder,
    required this.activeForeground,
    required this.onPressed,
  });

  /// Pill display label.
  final String label;

  /// Leading status icon.
  final IconData icon;

  /// True when the toggle is currently active.
  final bool active;

  /// Background color used when [active] is true.
  final Color activeFill;

  /// Border color used when [active] is true.
  final Color activeBorder;

  /// Foreground color used when [active] is true.
  final Color activeForeground;

  /// Tap callback; null disables interaction.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final enabled = onPressed != null;
    final bg = active
        ? (enabled ? activeFill : activeFill.withAlpha(0x66))
        : tokens.surfaceElevated;
    final fg = !enabled
        ? tokens.textMuted
        : (active ? activeForeground : tokens.textSecondary);
    return Semantics(
      button: true,
      toggled: active,
      enabled: enabled,
      label: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 48),
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: active && enabled ? activeBorder : tokens.border,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 15, color: fg),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen colour flash overlay for visual cues from AImation.
final class LiveCueOverlay extends StatelessWidget {
  /// Creates the cue overlay for [cue].
  const LiveCueOverlay({super.key, required this.cue});

  /// Active visual cue event.
  final CueEvent cue;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final (color, label) = switch (cue) {
      CueCountdown(:final seconds) => (tokens.warning, '$seconds'),
      CueStart() => (tokens.success, 'GO'),
      CueStop() => (tokens.danger, 'STOP'),
      CueNone() => (Colors.transparent, ''),
    };
    return IgnorePointer(
      child: ColoredBox(
        color: color.withAlpha(0xD8),
        child: Center(
          child: Text(
            label,
            style: tokens
                .mono(
                  fontSize: 96,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                )
                .copyWith(decoration: TextDecoration.none),
          ),
        ),
      ),
    );
  }
}

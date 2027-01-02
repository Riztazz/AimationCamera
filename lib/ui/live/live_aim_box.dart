import 'package:material_ui/material_ui.dart';

import '../../data/capture_controller.dart';
import '../../data/offline_capture_policy.dart';
import '../theme/studio_tokens.dart';
import '../widgets/studio_pill.dart';
import '../widgets/viewfinder_frame.dart';
import 'live_state.dart';

/// Computes the clockwise quarter-turns required to render a native camera
/// texture upright for [uiOrientation] given [sensorOrientationDeg].
int aimPreviewQuarterTurns({
  required int sensorOrientationDeg,
  required Orientation uiOrientation,
}) {
  if (uiOrientation == Orientation.landscape) return 0;
  final normalized = ((sensorOrientationDeg % 360) + 360) % 360;
  return (normalized ~/ 90) % 4;
}

/// Direction A cinema viewfinder with upright camera texture and HUD pills.
final class LiveAimBox extends StatelessWidget {
  /// Creates the aim viewfinder for [state].
  const LiveAimBox({
    super.key,
    required this.state,
    this.handlesCropAndRotation = false,
  });

  /// Current Live screen state.
  final LiveState state;

  /// Whether the native aim surface already rotates and mirrors the texture.
  final bool handlesCropAndRotation;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final uiOrientation = MediaQuery.orientationOf(context);
    final quarterTurns = aimPreviewQuarterTurns(
      sensorOrientationDeg: state.sensorOrientationDeg,
      uiOrientation: uiOrientation,
    );
    final rawAspect = (state.width > 0 && state.height > 0)
        ? state.width / state.height
        : 16 / 9;
    final displayAspect = quarterTurns.isOdd ? (1.0 / rawAspect) : rawAspect;
    final isOffline = state.mode == CaptureMode.offline;

    return ViewfinderFrame(
      isRecording: state.isRecording,
      showReticles: true,
      showGrid: true,
      topLeft: _buildTopLeftPill(tokens, isOffline: isOffline),
      topRight: _buildTopRightPill(isOffline: isOffline),
      bottomLeft: StudioPill(
        label:
            '${state.height}p${state.fps} - ${state.mbps.toStringAsFixed(1)}M',
        tone: StudioPillTone.hud,
        monospace: true,
        borderRadius: 8,
        fontSize: 10,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      bottomRight: StudioPill(
        label:
            '${state.shutterLabel} - ISO ${state.iso} - '
            '${state.exposureLocked ? 'LOCK' : 'AUTO'}',
        tone: StudioPillTone.hud,
        monospace: true,
        borderRadius: 8,
        fontSize: 10,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: state.isRecording
                ? const <Color>[
                    Color(0xFF21181C),
                    Color(0xFF101216),
                    Color(0xFF17151A),
                  ]
                : const <Color>[
                    Color(0xFF1B2028),
                    Color(0xFF101318),
                    Color(0xFF16181F),
                  ],
          ),
        ),
        child: state.aimTextureId != null
            ? Center(
                child: AspectRatio(
                  aspectRatio: displayAspect,
                  child: handlesCropAndRotation
                      ? Texture(textureId: state.aimTextureId!)
                      : _buildRotatedTexture(quarterTurns),
                ),
              )
            : Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'camera view, to aim (${state.frameCount} frames)',
                    textAlign: TextAlign.center,
                    style: tokens.mono(
                      fontSize: 11,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildTopLeftPill(StudioTokens tokens, {required bool isOffline}) {
    final Widget primary;
    if (state.isRecording) {
      primary = StudioPill(
        label: 'REC ${state.formattedRecordingTime}',
        tone: StudioPillTone.danger,
        filled: true,
        monospace: true,
        dotColor: state.recordingSeconds.isEven
            ? Colors.white
            : Colors.white.withAlpha(0x66),
      );
    } else if (state.offlineCountdownRemaining case final sec?) {
      primary = StudioPill(
        key: const Key('live.countdownBadge'),
        label: 'TIMER ${sec}s',
        tone: StudioPillTone.warning,
        filled: true,
        monospace: true,
      );
    } else if (isOffline) {
      primary = StudioPill(
        label: 'OFFLINE',
        tone: StudioPillTone.hud,
        monospace: true,
        dotColor: tokens.warning,
      );
    } else {
      primary = StudioPill(
        label: state.pcName,
        tone: StudioPillTone.hud,
        dotColor: tokens.success,
      );
    }
    if (!state.clapListening) return primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        primary,
        const SizedBox(width: 6),
        StudioPill(
          key: const Key('live.clapBadge'),
          label: state.clapAwaitingSecond ? 'CLAP 1/2' : 'CLAP',
          tone: state.clapAwaitingSecond
              ? StudioPillTone.warning
              : StudioPillTone.hud,
          filled: state.clapAwaitingSecond,
          monospace: true,
          dotColor: state.clapAwaitingSecond ? Colors.white : tokens.success,
        ),
      ],
    );
  }

  Widget _buildTopRightPill({required bool isOffline}) {
    if (state.depthEnabled) {
      return StudioPill(
        key: const Key('live.depthBadge'),
        label: state.depthBadgeLabel,
        tone: StudioPillTone.depth,
        filled: true,
        monospace: true,
      );
    }
    if (isOffline) {
      return StudioPill(
        label: formatOfflineStorageSummary(state),
        tone: StudioPillTone.hud,
        monospace: true,
      );
    }
    return StudioPill(
      label: '${state.height}p${state.fps}',
      tone: StudioPillTone.hud,
      monospace: true,
    );
  }

  Widget _buildRotatedTexture(int quarterTurns) {
    Widget child = RotatedBox(
      quarterTurns: quarterTurns,
      child: Texture(textureId: state.aimTextureId!),
    );
    if (state.lensFacing == 'front') {
      child = Transform.flip(flipX: true, child: child);
    }
    return child;
  }
}

/// Formats free storage and estimated offline recording duration for HUD pills.
String formatOfflineStorageSummary(LiveState state) {
  final freeMb = state.freeStorageMb;
  if (freeMb == null) return 'Free --';
  final gb = (freeMb / 1024.0).toStringAsFixed(1);
  final rem = state.remainingRecordSeconds;
  if (rem == null) return '$gb GB';
  return '$gb GB - ${formatRemainingStorageTime(rem)}';
}

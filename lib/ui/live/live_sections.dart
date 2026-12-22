import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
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

/// Banner showing a camera failure, link refusal, or disconnect reason.
final class LiveErrorBanner extends StatelessWidget {
  /// Creates an error banner with [title], [message], and optional [fix].
  const LiveErrorBanner({
    super.key,
    required this.title,
    required this.message,
    this.fix,
  });

  /// Short heading naming what stopped or refused the session.
  final String title;

  /// Plain description of the failure.
  final String message;

  /// Optional plain next step for the user.
  final String? fix;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.shade900,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(message, style: const TextStyle(color: Colors.white)),
          if (fix case final fixText?) ...<Widget>[
            const SizedBox(height: 4),
            Text(fixText, style: const TextStyle(color: Colors.white70)),
          ],
        ],
      ),
    );
  }
}

/// Banner shown during exclusive `stream=1` take upload when live streaming is paused.
final class LiveUploadBanner extends StatelessWidget {
  /// Creates an upload status banner for [state].
  const LiveUploadBanner({
    super.key,
    required this.state,
    required this.onCancel,
  });

  /// Current Live screen state.
  final LiveState state;

  /// Cancels the active upload.
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final pct = state.uploadFraction == null
        ? ''
        : ' (${(state.uploadFraction! * 100).round()}%)';
    return Container(
      key: const Key('live.uploadBanner'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blueGrey.shade900,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.lightBlueAccent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'Uploading ${state.uploadingTake ?? 'take'}$pct - live preview paused',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: state.uploadFraction),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              key: const Key('live.cancelUpload'),
              onPressed: onCancel,
              child: const Text('Cancel Upload'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Aim preview container with upright sensor rotation and optional REC badge.
final class LiveAimBox extends StatelessWidget {
  /// Creates the aim preview box for [state].
  const LiveAimBox({super.key, required this.state});

  /// Current Live screen state.
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    final uiOrientation = MediaQuery.orientationOf(context);
    final quarterTurns = aimPreviewQuarterTurns(
      sensorOrientationDeg: state.sensorOrientationDeg,
      uiOrientation: uiOrientation,
    );
    final rawAspect = (state.width > 0 && state.height > 0)
        ? state.width / state.height
        : 16 / 9;
    final displayAspect = quarterTurns.isOdd ? (1.0 / rawAspect) : rawAspect;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 240),
        child: AspectRatio(
          aspectRatio: displayAspect,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (state.aimTextureId != null)
                  _buildRotatedTexture(quarterTurns)
                else
                  Center(
                    child: Text(
                      'camera view, to aim (${state.frameCount} frames)',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ),
                if (state.isRecording)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.red,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'REC ${state.formattedRecordingTime}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                if (state.depthEnabled)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      key: const Key('live.depthBadge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.teal.shade700,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        state.depthBadgeLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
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

/// Column of active stream rows and rates.
final class LiveStreamRows extends StatelessWidget {
  /// Creates the stream summary rows for [state].
  const LiveStreamRows({super.key, required this.state});

  /// Current Live screen state.
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _streamRow(
          'Video ${state.height}p${state.fps}',
          '${state.mbps.toStringAsFixed(1)} Mbit/s',
        ),
        _streamRow('Frame time', '${state.frameRateHz} /s'),
        if (state.sendCameraMatrix)
          _streamRow('Camera matrix', '${state.frameRateHz} /s'),
        _streamRow(
          'Shutter ${state.shutterLabel}, ISO ${state.iso}',
          state.exposureLocked ? 'locked' : 'auto',
        ),
        if (state.sendImu)
          _streamRow('Gravity, gyroscope', '${state.frameRateHz} /s'),
        if (state.depthEnabled)
          _streamRow(
            state.depthWidth > 0 && state.depthHeight > 0
                ? 'LiDAR depth ${state.depthWidth}x${state.depthHeight}'
                : 'LiDAR depth',
            '${state.activeDepthHz} Hz',
          ),
      ],
    );
  }

  Widget _streamRow(String label, String rate) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          const Icon(Icons.circle, size: 10, color: Colors.green),
          const SizedBox(width: 8),
          Expanded(child: Text(label)),
          Text(rate, style: const TextStyle(fontFamily: 'monospace')),
        ],
      ),
    );
  }
}

/// Status box showing spool delay, drops, battery, thermal, and Wi-Fi state.
final class LiveStatusBox extends StatelessWidget {
  /// Creates the status box for [state].
  const LiveStatusBox({super.key, required this.state});

  /// Current Live screen state.
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black12,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Waiting to send: ${state.waitingSeconds.toStringAsFixed(1)} s   '
            'Dropped: ${state.droppedFrames}',
          ),
          Text(
            'Battery ${state.batteryPercent ?? '--'} %'
            '${state.charging ? ' (charging)' : ''}   '
            'Heat: ${state.heatState}   Wi-Fi: ${state.wifiState}',
          ),
          const Text('H.264 High, 1 key frame a second'),
        ],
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
    final (color, label) = switch (cue) {
      CueCountdown(:final seconds) => (Colors.amber, '$seconds'),
      CueStart() => (Colors.green, 'GO'),
      CueStop() => (Colors.red, 'STOP'),
      CueNone() => (Colors.transparent, ''),
    };
    return IgnorePointer(
      child: ColoredBox(
        color: color.withAlpha(210),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 96,
              fontWeight: FontWeight.bold,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

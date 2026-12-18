import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import 'live_view_model.dart';

/// Live screen: aim preview, REC badge, sent streams with rates, and status.
final class LiveView extends StatelessWidget {
  /// Creates the live screen.
  const LiveView({
    super.key,
    required this.viewModel,
    required this.onOpenSettings,
    required this.onDisconnected,
  });

  /// ViewModel holding live telemetry and commands.
  final LiveViewModel viewModel;

  /// Opens the Settings screen.
  final VoidCallback onOpenSettings;

  /// Returns to the Pair screen after Disconnect.
  final VoidCallback onDisconnected;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final state = viewModel.state;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Scaffold(
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              if (state.cameraError case final error?) ...[
                                _buildCameraError(error),
                                const SizedBox(height: 14),
                              ],
                              _buildAimBox(state),
                              const SizedBox(height: 14),
                              Text(
                                'Sending to ${state.pcName}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
                              ..._buildRows(state),
                              const SizedBox(height: 12),
                              _buildStatusBox(state),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: onOpenSettings,
                              child: const Text('Settings'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => unawaited(_disconnect()),
                              child: const Text('Disconnect'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (state.dimWhileRecording && state.isRecording)
              const IgnorePointer(child: ColoredBox(color: Colors.black54)),
            if (state.flashOnCues && state.activeCue is! CueNone)
              _buildCueOverlay(state.activeCue),
          ],
        );
      },
    );
  }

  Widget _buildCameraError(({String message, String fix}) error) {
    return Container(
      key: const Key('live.cameraError'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.red.shade900,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text(
            'Camera stopped',
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Text(error.message, style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 4),
          Text(error.fix, style: const TextStyle(color: Colors.white70)),
        ],
      ),
    );
  }

  Widget _buildAimBox(LiveState state) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 240),
      child: AspectRatio(
        aspectRatio: 16 / 9,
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
                Texture(textureId: state.aimTextureId!)
              else
                Center(
                  child: Text(
                    'camera view, to aim (${state.frameCount} frames)',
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
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildRows(LiveState state) {
    return <Widget>[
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
    ];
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

  Widget _buildStatusBox(LiveState state) {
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
            'Battery ${state.batteryPercent} %   '
            'Heat: ${state.heatState}   Wi-Fi: ${state.wifiState}',
          ),
          const Text('H.264 High, 1 key frame a second'),
        ],
      ),
    );
  }

  Widget _buildCueOverlay(CueEvent cue) {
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

  Future<void> _disconnect() async {
    await viewModel.disconnect();
    onDisconnected();
  }
}

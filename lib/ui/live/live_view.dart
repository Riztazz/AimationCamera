import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import 'live_offline_controls.dart';
import 'live_sections.dart';
import 'live_view_model.dart';

/// Live screen: aim preview, REC badge, sent streams or offline controls, and status.
final class LiveView extends StatelessWidget {
  /// Creates the live screen.
  const LiveView({
    super.key,
    required this.viewModel,
    required this.onOpenSettings,
    required this.onDisconnected,
    this.onOpenTakes,
  });

  /// ViewModel holding live telemetry and commands.
  final LiveViewModel viewModel;

  /// Opens the Settings screen.
  final VoidCallback onOpenSettings;

  /// Returns to the Pair screen after Disconnect or exiting offline mode.
  final VoidCallback onDisconnected;

  /// Optional callback to open Saved Takes from Live.
  final VoidCallback? onOpenTakes;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final state = viewModel.state;
          final isOffline = state.mode == CaptureMode.offline;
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
                                ..._buildErrorBanners(state),
                                if (state.isUploading) ...<Widget>[
                                  LiveUploadBanner(
                                    state: state,
                                    onCancel: () =>
                                        unawaited(viewModel.cancelUpload()),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                if (state.canStopAndSaveLocally) ...<Widget>[
                                  ElevatedButton(
                                    key: const Key('live.stopAndSaveLocally'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.amber.shade800,
                                      foregroundColor: Colors.white,
                                    ),
                                    onPressed: state.isFinalizing
                                        ? null
                                        : () => unawaited(
                                            viewModel.stopAndSaveLocally(),
                                          ),
                                    child: Text(
                                      state.isFinalizing
                                          ? 'Saving Locally...'
                                          : 'Stop & Save Locally',
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                if (state.savedLocallyNotice
                                    case final notice?) ...<Widget>[
                                  Container(
                                    key: const Key('live.savedNotice'),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.green.shade900,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      notice,
                                      style: const TextStyle(
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                ],
                                LiveAimBox(state: state),
                                const SizedBox(height: 14),
                                Text(
                                  isOffline
                                      ? 'Offline Recording (No PC)'
                                      : 'Sending to ${state.pcName}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                const SizedBox(height: 8),
                                if (isOffline) ...<Widget>[
                                  LiveOfflineControls(
                                    state: state,
                                    viewModel: viewModel,
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                LiveStreamRows(state: state),
                                const SizedBox(height: 12),
                                LiveStatusBox(state: state),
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
                            if (onOpenTakes != null) ...<Widget>[
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  key: const Key('live.takesButton'),
                                  onPressed: state.isRecording
                                      ? null
                                      : onOpenTakes,
                                  child: const Text('Takes'),
                                ),
                              ),
                            ],
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                key: const Key('live.disconnectButton'),
                                onPressed: state.canDisconnect
                                    ? () => unawaited(_disconnect())
                                    : null,
                                child: Text(isOffline ? 'Done' : 'Disconnect'),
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
                LiveCueOverlay(cue: state.activeCue),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildErrorBanners(LiveState state) {
    return <Widget>[
      if (state.linkError case final error?) ...<Widget>[
        LiveErrorBanner(
          key: const Key('live.linkError'),
          title: state.disconnectedReason != null
              ? 'Disconnected'
              : 'Link error',
          message: error.message,
          fix: error.fix,
        ),
        const SizedBox(height: 14),
      ] else if (state.disconnectedReason case final reason?) ...<Widget>[
        LiveErrorBanner(
          key: const Key('live.disconnected'),
          title: 'Disconnected',
          message: reason,
          fix: state.canStopAndSaveLocally
              ? 'Tap Stop & Save Locally to keep this take for later upload.'
              : 'Tap Disconnect, then Reconnect on the Pair screen.',
        ),
        const SizedBox(height: 14),
      ],
      if (state.cameraError case final error?) ...<Widget>[
        LiveErrorBanner(
          key: const Key('live.cameraError'),
          title: error.title,
          message: error.message,
          fix: error.fix,
        ),
        const SizedBox(height: 14),
      ],
    ];
  }

  Future<void> _disconnect() async {
    await viewModel.disconnect();
    onDisconnected();
  }
}

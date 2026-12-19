import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import 'live_sections.dart';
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
                              ..._buildErrorBanners(state),
                              LiveAimBox(state: state),
                              const SizedBox(height: 14),
                              Text(
                                'Sending to ${state.pcName}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 8),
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
              LiveCueOverlay(cue: state.activeCue),
          ],
        );
      },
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
          fix: 'Tap Disconnect, then Reconnect on the Pair screen.',
        ),
        const SizedBox(height: 14),
      ],
      if (state.cameraError case final error?) ...<Widget>[
        LiveErrorBanner(
          key: const Key('live.cameraError'),
          title: 'Camera stopped',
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

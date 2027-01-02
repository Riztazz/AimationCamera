import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import '../widgets/studio_buttons.dart';
import '../widgets/studio_scaffold.dart';
import 'live_offline_controls.dart';
import 'live_sections.dart';
import 'live_view_model.dart';

/// Live screen: Direction A cinema HUD viewfinder, telemetry or offline controls,
/// and thumb-friendly bottom dock.
final class LiveView extends StatefulWidget {
  /// Creates the live screen.
  const LiveView({
    super.key,
    required this.viewModel,
    required this.onOpenSettings,
    required this.onDisconnected,
    this.onOpenTakes,
    this.aimHandlesRotation = false,
  });

  /// ViewModel holding live telemetry and commands.
  final LiveViewModel viewModel;

  /// Opens the Settings screen.
  final VoidCallback onOpenSettings;

  /// Returns to the Pair screen after Disconnect or exiting offline mode.
  final VoidCallback onDisconnected;

  /// Optional callback to open Saved Takes from Live.
  final VoidCallback? onOpenTakes;

  /// Whether the native aim surface already applies rotation and mirror.
  final bool aimHandlesRotation;

  @override
  State<LiveView> createState() => _LiveViewState();
}

final class _LiveViewState extends State<LiveView> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    unawaited(
      widget.viewModel.setAppForeground(state == AppLifecycleState.resumed),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final isLandscapeScreen = screenSize.width > screenSize.height;

    return PopScope(
      canPop: false,
      child: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) {
          final state = widget.viewModel.state;
          final isOffline = state.mode == CaptureMode.offline;
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              StudioScaffold(
                maxContentWidth: isLandscapeScreen ? 880 : 560,
                body: _buildBody(state, isOffline: isOffline),
                bottomDock: isOffline
                    ? _buildOfflineDock(state)
                    : _buildLinkedDock(state),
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

  Widget _buildBody(LiveState state, {required bool isOffline}) {
    final banners = buildLiveBanners(
      state: state,
      onCancelUpload: () => unawaited(widget.viewModel.cancelUpload()),
      onStopAndSaveLocally: () =>
          unawaited(widget.viewModel.stopAndSaveLocally()),
    );
    final panel = isOffline
        ? LiveOfflineControls(
            state: state,
            viewModel: widget.viewModel,
            onOpenSettings: widget.onOpenSettings,
          )
        : LiveTelemetrySection(state: state);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape =
            constraints.maxWidth >= 500 && constraints.maxHeight < 420;
        if (isLandscape) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                flex: 6,
                child: LiveAimBox(
                  state: state,
                  handlesCropAndRotation: widget.aimHandlesRotation,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[...banners, panel],
                  ),
                ),
              ),
            ],
          );
        }

        final bannerCount = banners.length ~/ 2;
        final minPortraitHeight =
            (isOffline ? 560.0 : 320.0) + bannerCount * 140.0;
        if (constraints.maxHeight < minPortraitHeight) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ...banners,
                SizedBox(
                  height: isOffline ? 220 : 260,
                  child: LiveAimBox(
                    state: state,
                    handlesCropAndRotation: widget.aimHandlesRotation,
                  ),
                ),
                const SizedBox(height: 10),
                panel,
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ...banners,
            Expanded(
              child: LiveAimBox(
                state: state,
                handlesCropAndRotation: widget.aimHandlesRotation,
              ),
            ),
            const SizedBox(height: 10),
            panel,
          ],
        );
      },
    );
  }

  Widget _buildLinkedDock(LiveState state) {
    return Row(
      children: <Widget>[
        Expanded(
          child: StudioActionButton(
            label: 'Settings',
            onPressed: widget.onOpenSettings,
          ),
        ),
        if (widget.onOpenTakes != null) ...<Widget>[
          const SizedBox(width: 8),
          Expanded(
            child: StudioActionButton(
              key: const Key('live.takesButton'),
              label: 'Takes',
              onPressed: state.isRecording ? null : widget.onOpenTakes,
            ),
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: StudioActionButton(
            key: const Key('live.disconnectButton'),
            label: 'Disconnect',
            tone: StudioButtonTone.danger,
            onPressed: state.canDisconnect
                ? () => unawaited(_disconnect())
                : null,
          ),
        ),
      ],
    );
  }

  Widget _buildOfflineDock(LiveState state) {
    return Row(
      children: <Widget>[
        Expanded(
          child: widget.onOpenTakes != null
              ? StudioActionButton(
                  key: const Key('live.takesButton'),
                  label: 'Takes',
                  onPressed: state.isRecording ? null : widget.onOpenTakes,
                )
              : StudioActionButton(
                  label: 'Settings',
                  onPressed: widget.onOpenSettings,
                ),
        ),
        const SizedBox(width: 14),
        StudioShutterButton(
          key: const Key('offline.recordButton'),
          isRecording:
              state.isRecording || state.offlineCountdownRemaining != null,
          isBusy: state.isFinalizing,
          size: 64,
          onPressed: () => unawaited(widget.viewModel.toggleOfflineRecording()),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: StudioActionButton(
            key: const Key('live.disconnectButton'),
            label: 'Done',
            onPressed: state.canDisconnect
                ? () => unawaited(_disconnect())
                : null,
          ),
        ),
      ],
    );
  }

  Future<void> _disconnect() async {
    await widget.viewModel.disconnect();
    widget.onDisconnected();
  }
}

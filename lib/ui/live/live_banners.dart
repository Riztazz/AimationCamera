import 'package:material_ui/material_ui.dart';

import '../widgets/studio_buttons.dart';
import '../widgets/studio_status_banner.dart';
import 'live_state.dart';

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
    return StudioStatusBanner(
      tone: StudioBannerTone.error,
      title: title,
      message: message,
      fix: fix,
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
        ? null
        : '${(state.uploadFraction! * 100).round()}%';
    return StudioStatusBanner(
      key: const Key('live.uploadBanner'),
      tone: StudioBannerTone.upload,
      title: 'Uploading ${state.uploadingTake ?? 'take'}',
      message: 'Live preview paused',
      trailingLabel: pct,
      progress: state.uploadFraction,
      showProgress: true,
      actionLabel: 'Cancel Upload',
      actionKey: const Key('live.cancelUpload'),
      onAction: onCancel,
    );
  }
}

/// Builds the active status, error, upload, and recovery banners above the viewfinder.
List<Widget> buildLiveBanners({
  required LiveState state,
  required VoidCallback onCancelUpload,
  required VoidCallback onStopAndSaveLocally,
}) {
  return <Widget>[
    if (state.linkError case final error?) ...<Widget>[
      LiveErrorBanner(
        key: const Key('live.linkError'),
        title: state.disconnectedReason != null ? 'Disconnected' : 'Link error',
        message: error.message,
        fix: error.fix,
      ),
      const SizedBox(height: 10),
    ] else if (state.disconnectedReason case final reason?) ...<Widget>[
      LiveErrorBanner(
        key: const Key('live.disconnected'),
        title: 'Disconnected',
        message: reason,
        fix: state.canStopAndSaveLocally
            ? 'Tap Stop & Save Locally to keep this take for later upload.'
            : 'Tap Disconnect, then Reconnect on the Pair screen.',
      ),
      const SizedBox(height: 10),
    ],
    if (state.cameraError case final error?) ...<Widget>[
      LiveErrorBanner(
        key: const Key('live.cameraError'),
        title: error.title,
        message: error.message,
        fix: error.fix,
      ),
      const SizedBox(height: 10),
    ],
    if (state.clapError case final error?) ...<Widget>[
      StudioStatusBanner(
        key: const Key('live.clapError'),
        tone: StudioBannerTone.warning,
        title: 'Double-clap unavailable',
        message: error.message,
        fix: error.fix,
      ),
      const SizedBox(height: 10),
    ],
    if (state.isUploading) ...<Widget>[
      LiveUploadBanner(state: state, onCancel: onCancelUpload),
      const SizedBox(height: 10),
    ],
    if (state.canStopAndSaveLocally) ...<Widget>[
      StudioActionButton(
        key: const Key('live.stopAndSaveLocally'),
        tone: StudioButtonTone.primary,
        icon: Icons.save_alt,
        label: state.isFinalizing ? 'Saving Locally...' : 'Stop & Save Locally',
        onPressed: state.isFinalizing ? null : onStopAndSaveLocally,
      ),
      const SizedBox(height: 10),
    ],
    if (state.savedLocallyNotice case final notice?) ...<Widget>[
      StudioStatusBanner(
        key: const Key('live.savedNotice'),
        tone: StudioBannerTone.success,
        title: 'Saved locally',
        message: notice,
      ),
      const SizedBox(height: 10),
    ],
  ];
}

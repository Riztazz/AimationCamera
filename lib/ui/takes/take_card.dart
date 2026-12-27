import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

import '../theme/studio_tokens.dart';
import '../widgets/studio_buttons.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_pill.dart';

/// Card displaying one saved take with status, metadata chips, and actions.
final class TakeCard extends StatelessWidget {
  /// Creates a take card for [take].
  const TakeCard({
    super.key,
    required this.take,
    required this.isUploading,
    required this.canUpload,
    required this.onUpload,
    required this.onDelete,
  });

  /// Persisted take manifest rendered by this card.
  final pl.TakeManifest take;

  /// Whether this specific take is currently uploading.
  final bool isUploading;

  /// Whether the Upload button is enabled.
  final bool canUpload;

  /// Invoked when the user taps Upload.
  final VoidCallback onUpload;

  /// Invoked when the user taps Delete.
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final sizeMb = (take.bytes / (1024 * 1024)).toStringAsFixed(1);
    final duration = _formatDuration(take.durationS);
    final hasDepth = take.depthFrames > 0 || take.depthKind != null;

    return StudioCard(
      backgroundColor: tokens.surfaceElevated,
      borderColor: tokens.border,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  take.take,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StudioPill(
                label: take.complete ? 'Complete' : 'Interrupted',
                tone: take.complete
                    ? StudioPillTone.success
                    : StudioPillTone.warning,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                fontSize: 10,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${take.createdUtc} - $duration - $sizeMb MB',
            style: tokens.mono(
              fontSize: 11,
              fontWeight: FontWeight.w400,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              StudioPill(
                label: take.lens,
                tone: StudioPillTone.hud,
                monospace: true,
                borderRadius: 6,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                fontSize: 10,
              ),
              StudioPill(
                label: '${take.heightPx}p${take.fps}',
                tone: StudioPillTone.hud,
                monospace: true,
                borderRadius: 6,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                fontSize: 10,
              ),
              if (hasDepth)
                StudioPill(
                  label: _depthLabel(take.depthKind),
                  tone: StudioPillTone.depth,
                  monospace: true,
                  borderRadius: 6,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  fontSize: 10,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: StudioActionButton(
                  key: Key('takes.upload.${take.take}'),
                  label: isUploading ? 'Uploading...' : 'Upload',
                  tone: StudioButtonTone.primary,
                  icon: Icons.upload_rounded,
                  onPressed: canUpload ? onUpload : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: StudioActionButton(
                  key: Key('takes.delete.${take.take}'),
                  label: 'Delete',
                  tone: StudioButtonTone.danger,
                  onPressed: isUploading ? null : onDelete,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _depthLabel(String? kind) => switch (kind) {
    'lidar' => 'LiDAR',
    'tof' => 'ToF',
    _ => 'Depth',
  };

  String _formatDuration(double seconds) {
    final total = seconds.round();
    final mins = (total ~/ 60).toString().padLeft(2, '0');
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

import '../theme/studio_tokens.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_pill.dart';
import '../widgets/studio_scaffold.dart';
import '../widgets/studio_status_banner.dart';
import 'take_card.dart';
import 'takes_view_model.dart';

/// Saved Takes library: lists local takes with Delete confirmation and 1-click LAN upload.
final class TakesView extends StatelessWidget {
  /// Creates the Saved Takes screen.
  const TakesView({super.key, required this.viewModel});

  /// ViewModel holding takes list, upload state, and commands.
  final TakesViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) => _buildScaffold(context, viewModel.state),
    );
  }

  Widget _buildScaffold(BuildContext context, TakesState state) {
    final tokens = StudioTokens.of(context);
    return StudioScaffold(
      title: 'Saved Takes',
      subtitle: _summarySubtitle(state.takes),
      actions: <Widget>[
        StudioPill(
          label: state.isLinked ? 'Linked' : 'Offline',
          tone: state.isLinked
              ? StudioPillTone.success
              : StudioPillTone.neutral,
          dotColor: state.isLinked ? tokens.success : tokens.textMuted,
        ),
      ],
      body: _buildBody(context, tokens, state),
    );
  }

  Widget _buildBody(
    BuildContext context,
    StudioTokens tokens,
    TakesState state,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (state.isUploading) ...<Widget>[
          _buildUploadingBanner(state),
          const SizedBox(height: 10),
        ],
        if (state.statusMessage case final message?) ...<Widget>[
          _buildStatusMessage(tokens, message),
          const SizedBox(height: 10),
        ],
        Expanded(
          child: state.takes.isEmpty
              ? _buildEmptyState(tokens)
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: state.takes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) =>
                      _buildTakeCard(context, state, state.takes[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildUploadingBanner(TakesState state) {
    final pct = state.uploadFraction == null
        ? null
        : '${(state.uploadFraction! * 100).round()}%';
    return StudioStatusBanner(
      key: const Key('takes.uploadingCard'),
      tone: StudioBannerTone.upload,
      title: 'Uploading ${state.uploadingTake}',
      trailingLabel: pct,
      progress: state.uploadFraction,
      showProgress: true,
      actionLabel: 'Cancel',
      actionKey: const Key('takes.cancelUpload'),
      onAction: () => unawaited(viewModel.cancelUpload()),
    );
  }

  Widget _buildStatusMessage(StudioTokens tokens, String message) {
    return StudioCard(
      backgroundColor: tokens.surfaceElevated,
      borderColor: tokens.border,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: tokens.accentBright,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              key: const Key('takes.statusMessage'),
              style: TextStyle(fontSize: 12, color: tokens.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(StudioTokens tokens) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: StudioCard(
          backgroundColor: tokens.surface,
          borderColor: tokens.borderSubtle,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.movie_outlined, size: 36, color: tokens.textMuted),
              const SizedBox(height: 12),
              Text(
                'No saved takes on this phone.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTakeCard(
    BuildContext context,
    TakesState state,
    pl.TakeManifest take,
  ) {
    final isThisUploading = state.uploadingTake == take.take;
    final canUpload = state.isLinked && !state.isUploading;
    return TakeCard(
      take: take,
      isUploading: isThisUploading,
      canUpload: canUpload,
      onUpload: () => unawaited(viewModel.uploadTake(take.take)),
      onDelete: () => unawaited(_confirmDelete(context, take.take)),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String take) async {
    final tokens = StudioTokens.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: tokens.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
        title: Text(
          'Delete take?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        content: Text(
          'Permanently delete "$take" from this phone?',
          style: TextStyle(fontSize: 13, color: tokens.textSecondary),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: TextStyle(color: tokens.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Delete', style: TextStyle(color: tokens.dangerText)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      viewModel.deleteTake(take);
    }
  }

  String _summarySubtitle(List<pl.TakeManifest> takes) {
    final count = takes.length;
    final totalBytes = takes.fold<int>(0, (sum, take) => sum + take.bytes);
    final totalMb = (totalBytes / (1024 * 1024)).toStringAsFixed(1);
    final label = count == 1 ? 'take' : 'takes';
    return '$count $label - $totalMb MB';
  }
}

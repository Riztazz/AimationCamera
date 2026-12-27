import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';
import '../widgets/studio_buttons.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_scaffold.dart';
import '../widgets/studio_status_banner.dart';
import 'probe_view_model.dart';

/// Screen that runs the C1 iPhone hardware probe and displays its JSON report.
final class ProbeView extends StatelessWidget {
  /// Creates the probe screen bound to [viewModel].
  const ProbeView({super.key, required this.viewModel});

  /// ViewModel holding probe state and commands.
  final ProbeViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return StudioScaffold(
      title: 'AImation Camera Probe (C1)',
      subtitle: 'Lenses | Intrinsics | 4K60 | Clock',
      body: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) => _buildBody(context, viewModel.state),
      ),
    );
  }

  Widget _buildBody(BuildContext context, ProbeState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildActionRow(state),
        const SizedBox(height: 12),
        Expanded(child: _buildContent(context, state)),
      ],
    );
  }

  Widget _buildActionRow(ProbeState state) {
    final isRunning = state is ProbeRunning;
    final done = state is ProbeDone ? state : null;
    return Row(
      children: <Widget>[
        Expanded(
          child: StudioActionButton(
            label: isRunning ? 'Running...' : 'Run Probe',
            icon: Icons.play_arrow,
            tone: StudioButtonTone.primary,
            onPressed: isRunning ? null : () => unawaited(viewModel.runProbe()),
          ),
        ),
        if (done != null && done.savedPath.isNotEmpty) ...<Widget>[
          const SizedBox(width: 8),
          Expanded(
            child: StudioActionButton(
              label: 'Share JSON',
              icon: Icons.share,
              onPressed: () => unawaited(viewModel.shareReport()),
            ),
          ),
        ],
        if (done != null) ...<Widget>[
          const SizedBox(width: 8),
          Expanded(
            child: StudioActionButton(
              label: 'Copy JSON',
              icon: Icons.copy,
              onPressed: () =>
                  unawaited(Clipboard.setData(ClipboardData(text: done.json))),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildContent(BuildContext context, ProbeState state) {
    final tokens = StudioTokens.of(context);
    return switch (state) {
      ProbeIdle() => Center(
        child: StudioCard(
          padding: const EdgeInsets.all(16),
          backgroundColor: tokens.surface,
          borderColor: tokens.border,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.memory, size: 28, color: tokens.accentBright),
              const SizedBox(height: 10),
              Text(
                'Tap Run Probe to measure lenses, intrinsics, 4K60 encode, '
                'channel throughput, and clock drift (~75 s).',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
      ProbeRunning(:final stage) => Center(
        child: StudioCard(
          padding: const EdgeInsets.all(20),
          backgroundColor: tokens.surface,
          borderColor: tokens.border,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              CircularProgressIndicator(color: tokens.accent),
              const SizedBox(height: 16),
              Text(
                stage,
                textAlign: TextAlign.center,
                style: tokens.mono(fontSize: 12, color: tokens.textPrimary),
              ),
            ],
          ),
        ),
      ),
      ProbeDone(:final json, :final savedPath, :final shareError) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (savedPath.isNotEmpty) ...<Widget>[
            StudioStatusBanner(
              tone: StudioBannerTone.success,
              title: 'Probe report saved',
              message: savedPath,
            ),
            const SizedBox(height: 10),
          ],
          if (shareError != null) ...<Widget>[
            StudioStatusBanner(
              tone: StudioBannerTone.error,
              title: 'Share failed',
              message: shareError,
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: StudioCard(
              padding: const EdgeInsets.all(12),
              backgroundColor: tokens.surface,
              borderColor: tokens.border,
              child: SingleChildScrollView(
                child: SelectableText(
                  json,
                  style: tokens.mono(fontSize: 11, color: tokens.textPrimary),
                ),
              ),
            ),
          ),
        ],
      ),
    };
  }
}

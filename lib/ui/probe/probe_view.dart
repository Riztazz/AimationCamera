import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'probe_view_model.dart';

/// Screen that runs the C1 iPhone hardware probe and displays its JSON report.
final class ProbeView extends StatelessWidget {
  /// Creates the probe screen bound to [viewModel].
  const ProbeView({super.key, required this.viewModel});

  /// ViewModel holding probe state and commands.
  final ProbeViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('AImation Camera Probe (C1)')),
      body: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) => _buildBody(context, viewModel.state),
      ),
    );
  }

  Widget _buildBody(BuildContext context, ProbeState state) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildActionRow(context, state),
          const SizedBox(height: 12),
          Expanded(child: _buildContent(state)),
        ],
      ),
    );
  }

  Widget _buildActionRow(BuildContext context, ProbeState state) {
    final isRunning = state is ProbeRunning;
    final done = state is ProbeDone ? state : null;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        ElevatedButton(
          onPressed: isRunning ? null : () => unawaited(viewModel.runProbe()),
          child: Text(isRunning ? 'Running...' : 'Run Probe'),
        ),
        if (done != null && done.savedPath.isNotEmpty)
          ElevatedButton(
            onPressed: () => unawaited(viewModel.shareReport()),
            child: const Text('Share JSON'),
          ),
        if (done != null)
          OutlinedButton(
            onPressed: () =>
                unawaited(Clipboard.setData(ClipboardData(text: done.json))),
            child: const Text('Copy JSON'),
          ),
      ],
    );
  }

  Widget _buildContent(ProbeState state) {
    return switch (state) {
      ProbeIdle() => const Center(
        child: Text(
          'Tap Run Probe to measure lenses, intrinsics, 4K60 encode, '
          'channel throughput, and clock drift (~75 s).',
        ),
      ),
      ProbeRunning(:final stage) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(stage, textAlign: TextAlign.center),
          ],
        ),
      ),
      ProbeDone(:final json, :final savedPath, :final shareError) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (savedPath.isNotEmpty)
            Text('Saved: $savedPath', style: const TextStyle(fontSize: 12)),
          if (shareError != null)
            Text(
              'Share error: $shareError',
              style: const TextStyle(color: Colors.red),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: SingleChildScrollView(
              child: SelectableText(
                json,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    };
  }
}

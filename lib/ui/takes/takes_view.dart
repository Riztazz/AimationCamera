import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

import 'takes_view_model.dart';

/// Saved Takes library: lists local takes with Delete confirmation and 1-click LAN upload.
final class TakesView extends StatelessWidget {
  /// Creates the Saved Takes screen.
  const TakesView({super.key, required this.viewModel});

  /// ViewModel holding takes list, upload state, and commands.
  final TakesViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Saved Takes')),
      body: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) => _buildBody(context, viewModel.state),
      ),
    );
  }

  Widget _buildBody(BuildContext context, TakesState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (state.isUploading) _buildUploadingCard(state),
        if (state.statusMessage case final message?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(
              message,
              key: const Key('takes.statusMessage'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Expanded(
          child: state.takes.isEmpty
              ? const Center(
                  child: Text(
                    'No saved takes on this phone.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: state.takes.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) =>
                      _buildTakeTile(context, state, state.takes[index]),
                ),
        ),
      ],
    );
  }

  Widget _buildUploadingCard(TakesState state) {
    final pct = state.uploadFraction == null
        ? ''
        : ' ${(state.uploadFraction! * 100).round()}%';
    return Container(
      key: const Key('takes.uploadingCard'),
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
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
            'Uploading ${state.uploadingTake}$pct',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: state.uploadFraction),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              key: const Key('takes.cancelUpload'),
              onPressed: () => unawaited(viewModel.cancelUpload()),
              child: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTakeTile(
    BuildContext context,
    TakesState state,
    pl.TakeManifest take,
  ) {
    final sizeMb = (take.bytes / (1024 * 1024)).toStringAsFixed(1);
    final duration = _formatDuration(take.durationS);
    final isThisUploading = state.uploadingTake == take.take;
    final canUpload = state.isLinked && !state.isUploading;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  take.take,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              _statusBadge(complete: take.complete),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            take.createdUtc,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: Colors.grey),
          ),
          const SizedBox(height: 4),
          Text(
            '${take.lens} - ${take.heightPx}p${take.fps} - $duration - $sizeMb MB',
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: ElevatedButton(
                  key: Key('takes.upload.${take.take}'),
                  onPressed: canUpload
                      ? () => unawaited(viewModel.uploadTake(take.take))
                      : null,
                  child: Text(isThisUploading ? 'Uploading...' : 'Upload'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: Key('takes.delete.${take.take}'),
                onPressed: isThisUploading
                    ? null
                    : () => unawaited(_confirmDelete(context, take.take)),
                child: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusBadge({required bool complete}) {
    final color = complete ? Colors.green.shade800 : Colors.amber.shade800;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        complete ? 'Complete' : 'Interrupted',
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String take) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete take?'),
        content: Text('Permanently delete "$take" from this phone?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      viewModel.deleteTake(take);
    }
  }

  String _formatDuration(double seconds) {
    final total = seconds.round();
    final mins = total ~/ 60;
    final secs = (total % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }
}

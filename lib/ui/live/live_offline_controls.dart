import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/offline_capture_policy.dart';
import 'live_view_model.dart';

/// Compact controls panel shown on [LiveView] during standalone offline recording.
final class LiveOfflineControls extends StatelessWidget {
  /// Creates offline recording controls driven by [viewModel].
  const LiveOfflineControls({
    super.key,
    required this.state,
    required this.viewModel,
  });

  /// Current Live screen state.
  final LiveState state;

  /// ViewModel receiving offline control commands.
  final LiveViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final freeMb = state.freeStorageMb;
    final remSec = state.remainingRecordSeconds;
    final freeText = freeMb == null
        ? 'Free space: --'
        : 'Free space: ${(freeMb / 1024.0).toStringAsFixed(1)} GB'
              '${remSec == null ? '' : ' (${formatRemainingStorageTime(remSec)} left)'}';

    return Container(
      key: const Key('live.offlineControls'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black26,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(freeText, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              if (state.offlineLenses.isNotEmpty)
                Expanded(
                  child: DropdownButtonFormField<String>(
                    key: const Key('offline.lensPicker'),
                    initialValue: state.lensId,
                    decoration: const InputDecoration(
                      labelText: 'Lens',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: state.offlineLenses
                        .map(
                          (l) => DropdownMenuItem<String>(
                            value: l.id,
                            child: Text(l.label),
                          ),
                        )
                        .toList(),
                    onChanged: state.isRecording
                        ? null
                        : (id) {
                            if (id != null) {
                              unawaited(viewModel.selectOfflineLens(id));
                            }
                          },
                  ),
                ),
              if (state.offlineLenses.isNotEmpty &&
                  state.offlineModes.isNotEmpty)
                const SizedBox(width: 8),
              if (state.offlineModes.isNotEmpty)
                Expanded(
                  child: DropdownButtonFormField<OfflineModeOption>(
                    key: const Key('offline.modePicker'),
                    initialValue: state.selectedOfflineMode,
                    decoration: const InputDecoration(
                      labelText: 'Mode',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: state.offlineModes
                        .map(
                          (m) => DropdownMenuItem<OfflineModeOption>(
                            value: m,
                            child: Text('${m.label} (${m.mbps}M)'),
                          ),
                        )
                        .toList(),
                    onChanged: state.isRecording
                        ? null
                        : (opt) {
                            if (opt != null) {
                              unawaited(viewModel.selectOfflineMode(opt));
                            }
                          },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: const Key('offline.shutterPicker'),
                  initialValue: state.selectedShutterIndex,
                  decoration: const InputDecoration(
                    labelText: 'Shutter',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: List<DropdownMenuItem<int>>.generate(
                    offlineShutterPresets.length,
                    (i) => DropdownMenuItem<int>(
                      value: i,
                      child: Text(offlineShutterPresets[i].label),
                    ),
                  ),
                  onChanged: (idx) {
                    if (idx != null) {
                      unawaited(viewModel.selectOfflineShutter(idx));
                    }
                  },
                ),
              ),
              if (state.lensHasTorch && state.allowTorch) ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('offline.torchToggle'),
                  onPressed: () => unawaited(viewModel.toggleOfflineTorch()),
                  icon: Icon(
                    state.torchOn ? Icons.flashlight_on : Icons.flashlight_off,
                  ),
                  label: Text(state.torchOn ? 'Torch On' : 'Torch'),
                ),
              ],
              if (state.lensHasDepth) ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const Key('offline.depthToggle'),
                  onPressed: state.isRecording
                      ? null
                      : () => unawaited(viewModel.toggleOfflineDepth()),
                  child: Text(state.depthEnabled ? 'LiDAR On' : 'LiDAR'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            key: const Key('offline.recordButton'),
            style: ElevatedButton.styleFrom(
              backgroundColor: state.isRecording ? Colors.red : null,
              foregroundColor: state.isRecording ? Colors.white : null,
            ),
            onPressed: state.isFinalizing
                ? null
                : () => unawaited(viewModel.toggleOfflineRecording()),
            child: Text(
              state.isFinalizing
                  ? 'Saving...'
                  : (state.isRecording ? 'Stop Recording' : 'Record'),
            ),
          ),
        ],
      ),
    );
  }
}

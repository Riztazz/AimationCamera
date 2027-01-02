import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../../data/offline_capture_policy.dart';
import '../theme/studio_tokens.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_option_strip.dart';
import 'live_sections.dart';
import 'live_view_model.dart';

/// Compact Direction A pill controls shown on [LiveView] during offline capture.
final class LiveOfflineControls extends StatelessWidget {
  /// Creates offline recording controls driven by [viewModel].
  const LiveOfflineControls({
    super.key,
    required this.state,
    required this.viewModel,
    this.onOpenSettings,
  });

  /// Current Live screen state.
  final LiveState state;

  /// ViewModel receiving offline control commands.
  final LiveViewModel viewModel;

  /// Optional callback to open Settings from the offline controls header.
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final showTorch = state.lensHasTorch && state.allowTorch;
    final showDepth = state.lensHasDepth;

    return StudioCard(
      key: const Key('live.offlineControls'),
      padding: const EdgeInsets.all(10),
      backgroundColor: tokens.surface,
      borderColor: tokens.borderSubtle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _buildHeaderRow(tokens),
          if (state.offlineLenses.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            StudioOptionStrip<String>(
              key: const Key('offline.lensPicker'),
              label: 'Lens',
              monospace: false,
              enabled: !state.isRecording,
              selected: state.lensId,
              onSelected: state.isRecording
                  ? null
                  : (id) => unawaited(viewModel.selectOfflineLens(id)),
              options: state.offlineLenses
                  .map(
                    (l) =>
                        StudioOptionItem<String>(value: l.id, label: l.label),
                  )
                  .toList(),
            ),
          ],
          if (state.offlineModes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            StudioOptionStrip<OfflineModeOption>(
              key: const Key('offline.modePicker'),
              label: 'Mode',
              enabled: !state.isRecording,
              selected: state.selectedOfflineMode,
              onSelected: state.isRecording
                  ? null
                  : (opt) => unawaited(viewModel.selectOfflineMode(opt)),
              options: state.offlineModes
                  .map(
                    (m) => StudioOptionItem<OfflineModeOption>(
                      value: m,
                      label: '${m.label} ${m.mbps}M',
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: 8),
          StudioOptionStrip<int>(
            key: const Key('offline.shutterPicker'),
            label: 'Shutter',
            selected: state.selectedShutterIndex,
            onSelected: (idx) => unawaited(viewModel.selectOfflineShutter(idx)),
            options: List<StudioOptionItem<int>>.generate(
              offlineShutterPresets.length,
              (i) => StudioOptionItem<int>(
                value: i,
                label: offlineShutterPresets[i].label,
              ),
            ),
          ),
          const SizedBox(height: 8),
          StudioOptionStrip<int>(
            key: const Key('offline.timerPicker'),
            label: 'Timer',
            enabled:
                !state.isRecording && state.offlineCountdownRemaining == null,
            selected: state.offlineCountdownSeconds,
            onSelected:
                (state.isRecording || state.offlineCountdownRemaining != null)
                ? null
                : (sec) => unawaited(viewModel.selectOfflineCountdown(sec)),
            options: offlineCountdownPresets
                .map(
                  (sec) => StudioOptionItem<int>(
                    value: sec,
                    label: sec == 0 ? 'Off' : '${sec}s',
                  ),
                )
                .toList(),
          ),
          if (showTorch || showDepth) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                if (showTorch)
                  Expanded(
                    child: LiveTogglePill(
                      key: const Key('offline.torchToggle'),
                      label: state.torchOn ? 'Torch On' : 'Torch',
                      icon: state.torchOn
                          ? Icons.flashlight_on
                          : Icons.flashlight_off,
                      active: state.torchOn,
                      activeFill: tokens.warning.withAlpha(0x33),
                      activeBorder: tokens.warning,
                      activeForeground: tokens.warning,
                      onPressed: () =>
                          unawaited(viewModel.toggleOfflineTorch()),
                    ),
                  ),
                if (showTorch && showDepth) const SizedBox(width: 8),
                if (showDepth)
                  Expanded(
                    child: LiveTogglePill(
                      key: const Key('offline.depthToggle'),
                      label: state.depthEnabled ? 'LiDAR On' : 'LiDAR',
                      icon: Icons.layers_outlined,
                      active: state.depthEnabled,
                      activeFill: tokens.depthSurface,
                      activeBorder: tokens.depth,
                      activeForeground: Colors.white,
                      onPressed: state.isRecording
                          ? null
                          : () => unawaited(viewModel.toggleOfflineDepth()),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderRow(StudioTokens tokens) {
    return Row(
      children: <Widget>[
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: state.isRecording ? tokens.danger : tokens.warning,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            'Offline Recording (No PC)',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: tokens.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            formatOfflineStorageSummary(state),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: tokens.mono(fontSize: 10, color: tokens.accentBright),
          ),
        ),
        if (onOpenSettings case final openSettings?) ...<Widget>[
          const SizedBox(width: 6),
          SizedBox(
            key: const Key('offline.settingsButton'),
            width: 48,
            height: 48,
            child: Material(
              color: tokens.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: tokens.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: openSettings,
                child: Tooltip(
                  message: 'Settings',
                  child: Icon(
                    Icons.settings_outlined,
                    size: 20,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

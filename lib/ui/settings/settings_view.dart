import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../theme/studio_tokens.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_scaffold.dart';
import '../widgets/studio_toggle_row.dart';
import 'settings_view_model.dart';

/// Settings screen: phone capability opt-outs, unused features, and local flags.
final class SettingsView extends StatelessWidget {
  /// Creates the settings screen.
  const SettingsView({
    super.key,
    required this.viewModel,
    required this.onOpenProbe,
  });

  /// ViewModel holding settings state and commands.
  final SettingsViewModel viewModel;

  /// Opens the C1 hardware probe screen.
  final VoidCallback onOpenProbe;

  @override
  Widget build(BuildContext context) {
    return StudioScaffold(
      title: 'Settings',
      body: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) => _buildList(context, viewModel.state),
      ),
    );
  }

  Widget _buildList(BuildContext context, SettingsState state) {
    final tokens = StudioTokens.of(context);
    final prefs = state.prefs;
    final sendRows = <Widget>[
      if (state.hasCameraMatrix)
        StudioToggleRow(
          title: 'Camera matrix',
          subtitle: 'Per-frame intrinsics',
          value: prefs.sendCameraMatrix,
          onChanged: (v) => unawaited(viewModel.setSendCameraMatrix(v)),
        ),
      if (state.hasImu)
        StudioToggleRow(
          title: 'Gravity and gyroscope',
          subtitle: '6-axis IMU stream',
          value: prefs.sendImu,
          onChanged: (v) => unawaited(viewModel.setSendImu(v)),
        ),
      if (state.hasTorch)
        StudioToggleRow(
          title: 'Torch allowed',
          subtitle: 'Studio cue flash control',
          value: prefs.allowTorch,
          onChanged: (v) => unawaited(viewModel.setAllowTorch(v)),
        ),
    ];

    final unusedRows = state.notUsedYetLabels.isEmpty
        ? <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(
                'None',
                style: TextStyle(fontSize: 13, color: tokens.textMuted),
              ),
            ),
          ]
        : state.notUsedYetLabels
              .map(
                (label) => Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 13, color: tokens.textSecondary),
                  ),
                ),
              )
              .toList(growable: false);

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: <Widget>[
        if (sendRows.isNotEmpty) ...<Widget>[
          StudioSectionGroup(title: 'THIS PHONE SENDS', children: sendRows),
          const SizedBox(height: 14),
        ],
        StudioSectionGroup(
          title: 'ON THIS PHONE',
          children: <Widget>[
            StudioToggleRow(
              title: 'Dim screen while recording',
              subtitle: 'Saves battery on tripod',
              value: prefs.dimWhileRecording,
              onChanged: (v) => unawaited(viewModel.setDimWhileRecording(v)),
            ),
            StudioToggleRow(
              title: 'Flash the screen on cues',
              subtitle: 'Countdown, GO, and STOP',
              value: prefs.flashOnCues,
              onChanged: (v) => unawaited(viewModel.setFlashOnCues(v)),
            ),
            StudioToggleRow(
              key: const Key('settings.handsFreeClapToggle'),
              title: 'Hands-free double-clap',
              subtitle: 'Clap twice on Live to start or stop (on-device only, never recorded)',
              value: prefs.handsFreeClap,
              onChanged: (v) => unawaited(viewModel.setHandsFreeClap(v)),
            ),
            if (state.hasTorch)
              StudioToggleRow(
                key: const Key('settings.offlineFlashTorchToggle'),
                title: 'Flash torch on offline start',
                subtitle: 'Brief flash when standalone recording starts',
                value: prefs.offlineFlashTorch,
                onChanged: (v) => unawaited(viewModel.setOfflineFlashTorch(v)),
              ),
            if (state.hasDepth)
              StudioToggleRow(
                key: const Key('settings.offlineDepthToggle'),
                title: 'LiDAR depth (offline)',
                subtitle: 'Caps 1080p60 to 1080p30 while on',
                value: prefs.offlineDepth,
                onChanged: (v) => unawaited(viewModel.setOfflineDepth(v)),
              ),
          ],
        ),
        const SizedBox(height: 14),
        StudioSectionGroup(title: 'FOUND, NOT USED YET', children: unusedRows),
        const SizedBox(height: 14),
        StudioSectionGroup(
          title: 'SET FROM AIMATION',
          backgroundColor: tokens.surface,
          borderColor: tokens.borderSubtle,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Text(
                'Lens, mode, shutter, ISO, focus, colour.',
                style: TextStyle(fontSize: 13, color: tokens.textSecondary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _buildProbeCard(tokens),
        if (state.expiresDays case final days?) ...<Widget>[
          const SizedBox(height: 14),
          _buildExpiryFooter(tokens, days),
        ],
      ],
    );
  }

  Widget _buildProbeCard(StudioTokens tokens) {
    return StudioCard(
      key: const Key('settings.hardwareProbe'),
      backgroundColor: tokens.surfaceElevated,
      borderColor: tokens.border,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: onOpenProbe,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'Hardware probe (C1)',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'app $appVersion  protocol $protocolVersion',
                    style: tokens.mono(
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: tokens.accentBright,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpiryFooter(StudioTokens tokens, int days) {
    final isUrgent = days <= 3;
    if (isUrgent) {
      return StudioCard(
        key: const Key('settings.expiryFooter'),
        backgroundColor: tokens.warning.withAlpha(0x1F),
        borderColor: tokens.warning.withAlpha(0x66),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          'This app expires in $days days',
          textAlign: TextAlign.center,
          style: tokens.mono(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: tokens.warning,
          ),
        ),
      );
    }
    return Padding(
      key: const Key('settings.expiryFooter'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        'This app expires in $days days',
        textAlign: TextAlign.center,
        style: tokens.mono(
          fontSize: 11,
          fontWeight: FontWeight.w400,
          color: tokens.textSecondary,
        ),
      ),
    );
  }
}

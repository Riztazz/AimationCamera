import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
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
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) => _buildList(context, viewModel.state),
      ),
    );
  }

  Widget _buildList(BuildContext context, SettingsState state) {
    final prefs = state.prefs;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _sectionHeader(context, 'THIS PHONE SENDS'),
        if (state.hasCameraMatrix)
          SwitchListTile(
            title: const Text('Camera matrix'),
            value: prefs.sendCameraMatrix,
            onChanged: (v) => unawaited(viewModel.setSendCameraMatrix(v)),
          ),
        if (state.hasImu)
          SwitchListTile(
            title: const Text('Gravity and gyroscope'),
            value: prefs.sendImu,
            onChanged: (v) => unawaited(viewModel.setSendImu(v)),
          ),
        if (state.hasTorch)
          SwitchListTile(
            title: const Text('Torch allowed'),
            value: prefs.allowTorch,
            onChanged: (v) => unawaited(viewModel.setAllowTorch(v)),
          ),
        const SizedBox(height: 16),
        _sectionHeader(context, 'FOUND, NOT USED YET'),
        if (state.notUsedYetLabels.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text('None', style: TextStyle(color: Colors.grey)),
          )
        else
          ...state.notUsedYetLabels.map(
            (label) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(label, style: const TextStyle(color: Colors.grey)),
            ),
          ),
        const SizedBox(height: 16),
        _sectionHeader(context, 'ON THIS PHONE'),
        SwitchListTile(
          title: const Text('Dim screen while recording'),
          value: prefs.dimWhileRecording,
          onChanged: (v) => unawaited(viewModel.setDimWhileRecording(v)),
        ),
        SwitchListTile(
          title: const Text('Flash the screen on cues'),
          value: prefs.flashOnCues,
          onChanged: (v) => unawaited(viewModel.setFlashOnCues(v)),
        ),
        if (state.hasDepth)
          SwitchListTile(
            key: const Key('settings.offlineDepthToggle'),
            title: const Text('LiDAR depth (offline)'),
            subtitle: const Text('Caps 1080p60 to 1080p30 while on'),
            value: prefs.offlineDepth,
            onChanged: (v) => unawaited(viewModel.setOfflineDepth(v)),
          ),
        const SizedBox(height: 16),
        _sectionHeader(context, 'SET FROM AIMATION'),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Text('Lens, mode, shutter, ISO, focus, colour.'),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: onOpenProbe,
          child: const Text('Hardware probe (C1)'),
        ),
        const SizedBox(height: 20),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'app $appVersion  protocol $protocolVersion',
            style: TextStyle(fontFamily: 'monospace', color: Colors.grey),
          ),
        ),
        if (state.expiresDays case final days?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(
              'This app expires in $days days',
              style: TextStyle(color: days <= 3 ? Colors.amber : Colors.grey),
            ),
          ),
      ],
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Colors.grey),
      ),
    );
  }
}

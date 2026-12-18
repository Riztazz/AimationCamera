import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/probe_repository.dart';
import '../ui/probe/probe_view.dart';
import '../ui/probe/probe_view_model.dart';

/// Root widget and composition root for AImation Camera.
final class AimationCameraApp extends StatefulWidget {
  /// Creates the app, optionally overriding [gateway] for tests.
  const AimationCameraApp({super.key, this.gateway});

  /// Optional gateway override used in widget tests.
  final ProbeGateway? gateway;

  @override
  State<AimationCameraApp> createState() => _AimationCameraAppState();
}

final class _AimationCameraAppState extends State<AimationCameraApp> {
  late final ProbeViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    final gateway =
        widget.gateway ??
        (defaultTargetPlatform == TargetPlatform.iOS
            ? PigeonProbeGateway()
            : FakeProbeGateway());
    _viewModel = ProbeViewModel(repository: ProbeRepository(gateway: gateway));
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AImation Camera',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blueGrey),
      ),
      home: ProbeView(viewModel: _viewModel),
    );
  }
}

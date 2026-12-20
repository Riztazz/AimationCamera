import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../data/camera_backend.dart';
import '../data/link_client.dart';
import '../data/link_repository.dart';
import '../data/pairing_store.dart';
import '../data/probe_repository.dart';
import '../ui/live/live_view.dart';
import '../ui/live/live_view_model.dart';
import '../ui/pair/pair_view.dart';
import '../ui/pair/pair_view_model.dart';
import '../ui/probe/probe_view.dart';
import '../ui/probe/probe_view_model.dart';
import '../ui/settings/settings_view.dart';
import '../ui/settings/settings_view_model.dart';

/// Root widget and composition root for AImation Camera.
final class AimationCameraApp extends StatefulWidget {
  /// Creates the app with optional dependency overrides for tests.
  const AimationCameraApp({
    super.key,
    this.cameraBackend,
    this.linkClient,
    this.createLink,
    this.pairingStore,
    this.probeGateway,
  });

  /// Optional camera backend override.
  final CameraBackend? cameraBackend;

  /// Optional link client override (owned by the caller).
  final LinkClient? linkClient;

  /// Optional factory for creating a [LinkClient] owned by this widget.
  @visibleForTesting
  final LinkClient Function()? createLink;

  /// Optional pairing store override.
  final PairingStore? pairingStore;

  /// Optional probe gateway override.
  final ProbeGateway? probeGateway;

  @override
  State<AimationCameraApp> createState() => _AimationCameraAppState();
}

final class _AimationCameraAppState extends State<AimationCameraApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  late final CameraBackend _camera;
  late final LinkClient _link;
  late final PairingStore _store;
  late final bool _ownsCamera;
  late final bool _ownsLink;
  late final PairViewModel _pairVm;
  late final LiveViewModel _liveVm;
  late final SettingsViewModel _settingsVm;
  late final ProbeViewModel _probeVm;

  @override
  void initState() {
    super.initState();
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    final screen = !kIsWeb && !isMobile
        ? (Platform.environment['AIMATION_SCREEN'] ?? '')
        : '';
    _ownsCamera = widget.cameraBackend == null;
    _camera =
        widget.cameraBackend ??
        (isMobile ? PigeonCameraBackend() : FakeCameraBackend());
    _ownsLink = widget.linkClient == null;
    _link =
        widget.linkClient ??
        widget.createLink?.call() ??
        (screen == 'live'
            ? FakeLinkClient()
            : LinkRepository(
                readDeviceStatus: _camera.deviceStatus,
                readHostTimeNs: _camera.hostTimeNs,
              ));
    _store = widget.pairingStore ?? SharedPrefsPairingStore();
    final probeGateway =
        widget.probeGateway ??
        (defaultTargetPlatform == TargetPlatform.iOS
            ? PigeonProbeGateway()
            : FakeProbeGateway());

    _pairVm = PairViewModel(camera: _camera, link: _link, store: _store);
    _liveVm = LiveViewModel(camera: _camera, link: _link, store: _store);
    _settingsVm = SettingsViewModel(
      camera: _camera,
      link: _link,
      store: _store,
    );
    _probeVm = ProbeViewModel(
      repository: ProbeRepository(gateway: probeGateway),
    );
    unawaited(_pairVm.init());
    if (screen == 'live') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLive());
    } else if (screen == 'settings') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openSettings());
    }
  }

  @override
  void dispose() {
    _pairVm.dispose();
    _liveVm.dispose();
    _settingsVm.dispose();
    _probeVm.dispose();
    if (_ownsLink) {
      switch (_link) {
        case final LinkRepository repo:
          unawaited(repo.dispose());
        case final FakeLinkClient fake:
          unawaited(fake.dispose());
      }
    }
    if (_ownsCamera) {
      if (_camera case final FakeCameraBackend fake) {
        unawaited(fake.dispose());
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AImation Camera',
      navigatorKey: _navKey,
      theme: ThemeData.dark(useMaterial3: true),
      home: PairView(
        viewModel: _pairVm,
        onPaired: _openLive,
        onOpenSettings: _openSettings,
      ),
    );
  }

  void _openLive() {
    unawaited(_liveVm.start());
    unawaited(
      _navKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => LiveView(
            viewModel: _liveVm,
            onOpenSettings: _openSettings,
            onDisconnected: () {
              _pairVm.resetPaired();
              _navKey.currentState?.pop();
            },
          ),
        ),
      ),
    );
  }

  void _openSettings() {
    unawaited(_settingsVm.init());
    unawaited(
      _navKey.currentState
          ?.push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  SettingsView(viewModel: _settingsVm, onOpenProbe: _openProbe),
            ),
          )
          .then((_) => _liveVm.reloadPrefs()),
    );
  }

  void _openProbe() {
    unawaited(
      _navKey.currentState?.push(
        MaterialPageRoute<void>(builder: (_) => ProbeView(viewModel: _probeVm)),
      ),
    );
  }
}

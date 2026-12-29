import 'dart:async';
import 'dart:io' show Directory, Platform;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../data/camera_backend.dart';
import '../data/capture_controller.dart';
import '../data/link_client.dart';
import '../data/link_repository.dart';
import '../data/local_network_permission.dart';
import '../data/pairing_store.dart';
import '../data/probe_repository.dart';
import '../data/take_store_repository.dart';
import '../ui/live/live_view.dart';
import '../ui/live/live_view_model.dart';
import '../ui/pair/pair_view.dart';
import '../ui/pair/pair_view_model.dart';
import '../ui/probe/probe_view.dart';
import '../ui/probe/probe_view_model.dart';
import '../ui/settings/settings_view.dart';
import '../ui/settings/settings_view_model.dart';
import '../ui/takes/takes_view.dart';
import '../ui/takes/takes_view_model.dart';
import '../ui/theme/studio_theme.dart';

/// Root widget and composition root for AImation Camera.
final class AimationCameraApp extends StatefulWidget {
  /// Creates the app with optional dependency overrides for tests.
  const AimationCameraApp({
    super.key,
    this.cameraBackend,
    this.linkClient,
    this.createLink,
    this.localNetworkPermission,
    this.pairingStore,
    this.probeGateway,
    this.takesDir,
    this.takeStore,
    this.aimHandlesRotation = false,
    this.useQrScanner,
    this.scannerController,
  });

  /// Optional camera backend override.
  final CameraBackend? cameraBackend;

  /// Optional link client override (owned by the caller).
  final LinkClient? linkClient;

  /// Optional factory for creating a [LinkClient] owned by this widget.
  @visibleForTesting
  final LinkClient Function()? createLink;

  /// Optional local network permission gate override for tests.
  final LocalNetworkPermission? localNetworkPermission;

  /// Optional pairing store override.
  final PairingStore? pairingStore;

  /// Optional probe gateway override.
  final ProbeGateway? probeGateway;

  /// Optional root directory override for the persistent `TakeStore`.
  final Directory? takesDir;

  /// Optional pre-opened [TakeStoreRepository] override (owned by the caller).
  final TakeStoreRepository? takeStore;

  /// Whether the native aim preview surface already applies rotation and mirror.
  final bool aimHandlesRotation;

  /// Optional override forwarded to [PairView.useQrScanner] for widget tests.
  @visibleForTesting
  final bool? useQrScanner;

  /// Optional scanner controller forwarded to [PairView] for widget tests.
  @visibleForTesting
  final MobileScannerController? scannerController;

  @override
  State<AimationCameraApp> createState() => _AimationCameraAppState();
}

final class _AimationCameraAppState extends State<AimationCameraApp> {
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  final RouteObserver<ModalRoute<void>> _routeObserver =
      RouteObserver<ModalRoute<void>>();
  late final CameraBackend _camera;
  late final TakeStoreRepository _takeStore;
  late final LinkClient _link;
  late final CaptureController _capture;
  late final PairingStore _store;
  late final bool _ownsCamera;
  late final bool _ownsTakeStore;
  late final bool _ownsLink;
  late final PairViewModel _pairVm;
  late final LiveViewModel _liveVm;
  late final TakesViewModel _takesVm;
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
    _ownsTakeStore = widget.takeStore == null;
    _takeStore =
        widget.takeStore ?? TakeStoreRepository.open(takesDir: widget.takesDir);
    unawaited(_takeStore.excludeFromBackup(_camera));
    _ownsLink = widget.linkClient == null;
    _link =
        widget.linkClient ??
        widget.createLink?.call() ??
        (screen == 'live'
            ? FakeLinkClient()
            : LinkRepository(
                takeStore: _takeStore,
                readDeviceStatus: _camera.deviceStatus,
                readHostTimeNs: _camera.hostTimeNs,
                localNetworkPermission:
                    widget.localNetworkPermission ??
                    MethodChannelLocalNetworkPermission(),
              ));
    _capture = CaptureController(
      camera: _camera,
      link: _link,
      takeStore: _takeStore,
    );
    _store = widget.pairingStore ?? SharedPrefsPairingStore();
    final probeGateway =
        widget.probeGateway ??
        (isMobile ? PigeonProbeGateway() : FakeProbeGateway());

    _pairVm = PairViewModel(
      camera: _camera,
      link: _link,
      store: _store,
      takeStore: _takeStore,
    );
    _liveVm = LiveViewModel(
      camera: _camera,
      link: _link,
      store: _store,
      takeStore: _takeStore,
      capture: _capture,
    );
    _takesVm = TakesViewModel(
      takeStore: _takeStore,
      link: _link,
      capture: _capture,
    );
    _settingsVm = SettingsViewModel(
      camera: _camera,
      link: _link,
      store: _store,
      capture: _capture,
    );
    _probeVm = ProbeViewModel(
      repository: ProbeRepository(gateway: probeGateway),
    );
    unawaited(_pairVm.init());
    if (screen == 'live') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLive());
    } else if (screen == 'offline') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openLiveOffline());
    } else if (screen == 'takes') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openTakes());
    } else if (screen == 'settings') {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openSettings());
    }
  }

  @override
  void dispose() {
    _pairVm.dispose();
    _liveVm.dispose();
    _takesVm.dispose();
    _settingsVm.dispose();
    _probeVm.dispose();
    _capture.dispose();
    if (_ownsLink) {
      switch (_link) {
        case final LinkRepository repo:
          unawaited(repo.dispose());
        case final FakeLinkClient fake:
          unawaited(fake.dispose());
      }
    }
    if (_ownsTakeStore) {
      _takeStore.close();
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
      navigatorObservers: <NavigatorObserver>[_routeObserver],
      theme: StudioTheme.dark(),
      home: PairView(
        viewModel: _pairVm,
        onPaired: _openLive,
        onRecordOffline: _openLiveOffline,
        onOpenTakes: _openTakes,
        onOpenSettings: _openSettings,
        useQrScanner: widget.useQrScanner,
        routeObserver: _routeObserver,
        scannerController: widget.scannerController,
      ),
    );
  }

  void _openLive() {
    unawaited(
      _navKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => LiveView(
            viewModel: _liveVm,
            aimHandlesRotation: widget.aimHandlesRotation,
            onOpenSettings: _openSettings,
            onOpenTakes: _openTakes,
            onDisconnected: () {
              _pairVm.resetPaired();
              _navKey.currentState?.pop();
            },
          ),
        ),
      ),
    );
    unawaited(_liveVm.start());
  }

  void _openLiveOffline() {
    unawaited(
      _navKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => LiveView(
            viewModel: _liveVm,
            aimHandlesRotation: widget.aimHandlesRotation,
            onOpenSettings: _openSettings,
            onOpenTakes: _openTakes,
            onDisconnected: () {
              _pairVm.refreshTakeCount();
              _navKey.currentState?.pop();
            },
          ),
        ),
      ),
    );
    unawaited(_liveVm.startOffline());
  }

  void _openTakes() {
    _takesVm.refresh();
    unawaited(
      _navKey.currentState
          ?.push(
            MaterialPageRoute<void>(
              builder: (_) => TakesView(viewModel: _takesVm),
            ),
          )
          .then((_) => _pairVm.refreshTakeCount()),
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

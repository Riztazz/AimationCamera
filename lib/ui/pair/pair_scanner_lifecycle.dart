import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Manages [MobileScannerController] creation, route-aware teardown, and
/// serialized `stop()` before navigation for the Pair screen.
mixin PairScannerLifecycle<T extends StatefulWidget>
    on State<T>, RouteAware, WidgetsBindingObserver {
  MobileScannerController? _scannerController;
  bool _ownsScannerController = false;
  ModalRoute<void>? _subscribedRoute;
  Future<void>? _pendingStop;
  bool _isRouteActive = true;
  bool _scanConsumed = false;
  bool _navigating = false;

  /// Whether the QR camera scanner should be active on this platform/test.
  bool get showScanner;

  /// Optional route observer driving scanner unmount when covered.
  RouteObserver<ModalRoute<void>>? get scannerRouteObserver;

  /// Optional externally owned scanner controller override for tests.
  MobileScannerController? get injectedScannerController;

  /// True while pairing succeeded and Live is active.
  bool get isPairCompleted;

  /// True while a pairing connection attempt is currently in flight.
  bool get isPairConnecting;

  /// Active scanner controller, or null when [showScanner] is false.
  MobileScannerController? get activeScannerController => _scannerController;

  /// True while Pair is the top-most route and the scanner may stay mounted.
  bool get isScannerRouteActive => _isRouteActive;

  /// True if a barcode detection has already triggered an in-flight pair attempt.
  bool get scanConsumed => _scanConsumed;

  /// Updates the consumed-scan latch.
  set scanConsumed(bool value) => _scanConsumed = value;

  /// Reconciles the active [MobileScannerController] with current widget config.
  void syncScannerController() {
    if (!showScanner) {
      if (_ownsScannerController) {
        unawaited(_scannerController?.dispose());
      }
      _scannerController = null;
      _ownsScannerController = false;
      return;
    }
    final injected = injectedScannerController;
    if (injected != null) {
      if (_ownsScannerController) {
        unawaited(_scannerController?.dispose());
      }
      _scannerController = injected;
      _ownsScannerController = false;
    } else if (_scannerController == null) {
      _scannerController = MobileScannerController();
      _ownsScannerController = true;
    }
  }

  /// Subscribes to [scannerRouteObserver] for the current [ModalRoute].
  void syncRouteSubscription() {
    final route = ModalRoute.of(context);
    if (route == _subscribedRoute) return;
    if (_subscribedRoute != null) {
      scannerRouteObserver?.unsubscribe(this);
    }
    _subscribedRoute = route;
    if (route != null) {
      scannerRouteObserver?.subscribe(this, route);
      _isRouteActive = route.isCurrent;
    }
  }

  /// Moves the route subscription when [oldObserver] changes.
  void updateRouteObserver(RouteObserver<ModalRoute<void>>? oldObserver) {
    if (oldObserver == scannerRouteObserver) return;
    oldObserver?.unsubscribe(this);
    final route = _subscribedRoute;
    if (route != null) {
      scannerRouteObserver?.subscribe(this, route);
      _isRouteActive = route.isCurrent;
    }
  }

  /// Re-arms QR scanning once pairing ends and no attempt is in flight.
  void rearmScannerIfIdle() {
    if (!isPairCompleted && !isPairConnecting) {
      _scanConsumed = false;
    }
  }

  /// Disposes any owned scanner controller and unsubscribes route/lifecycle hooks.
  void disposeScannerLifecycle() {
    WidgetsBinding.instance.removeObserver(this);
    scannerRouteObserver?.unsubscribe(this);
    if (_ownsScannerController) {
      unawaited(_scannerController?.dispose());
    }
  }

  /// Awaits scanner teardown before invoking [navigate] once.
  Future<void> navigateAfterScannerStop(VoidCallback? navigate) async {
    if (navigate == null || _navigating) return;
    _navigating = true;
    try {
      await stopScanner();
      if (mounted) navigate();
    } finally {
      _navigating = false;
    }
  }

  /// Stops the active scanner controller, coalescing concurrent calls.
  Future<void> stopScanner() {
    final inFlight = _pendingStop;
    if (inFlight != null) return inFlight;
    final controller = _scannerController;
    if (controller == null) return Future<void>.value();
    final future = () async {
      try {
        await controller.stop();
      } on Object {
        // Ignore platform errors when the scanner was never started.
      }
    }();
    _pendingStop = future;
    return future.whenComplete(() {
      if (identical(_pendingStop, future)) {
        _pendingStop = null;
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _scannerController;
    if (controller == null || !_isRouteActive || isPairCompleted) return;
    if (!controller.value.hasCameraPermission) return;
    switch (state) {
      case AppLifecycleState.inactive:
        unawaited(stopScanner());
      case AppLifecycleState.resumed:
        if (!controller.value.isStarting && !controller.value.isRunning) {
          unawaited(controller.start());
        }
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        return;
    }
  }

  @override
  void didPush() {
    if (!mounted) return;
    rearmScannerIfIdle();
    setState(() => _isRouteActive = true);
  }

  @override
  void didPushNext() {
    if (!mounted) return;
    setState(() => _isRouteActive = false);
    unawaited(stopScanner());
  }

  @override
  void didPopNext() {
    if (!mounted) return;
    rearmScannerIfIdle();
    setState(() => _isRouteActive = true);
  }

  @override
  void didPop() {
    if (!mounted) return;
    setState(() => _isRouteActive = false);
    unawaited(stopScanner());
  }
}

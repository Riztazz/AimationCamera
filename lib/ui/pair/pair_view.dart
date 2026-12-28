import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../widgets/studio_scaffold.dart';
import 'pair_scanner_lifecycle.dart';
import 'pair_sections.dart';
import 'pair_view_model.dart';

/// Pair screen: QR scanner on iOS and Android, URL paste field on Windows,
/// Reconnect, standalone offline recording entry, and Saved Takes library button.
final class PairView extends StatefulWidget {
  /// Creates the pair screen.
  const PairView({
    super.key,
    required this.viewModel,
    required this.onPaired,
    required this.onOpenSettings,
    this.onRecordOffline,
    this.onOpenTakes,
    this.useQrScanner,
    this.routeObserver,
    this.scannerController,
  });

  /// ViewModel holding pair state and commands.
  final PairViewModel viewModel;

  /// Called once pairing succeeds to navigate to Live.
  final VoidCallback onPaired;

  /// Opens Settings (and hardware probe).
  final VoidCallback onOpenSettings;

  /// Opens Live in standalone offline recording mode (no PC required).
  final VoidCallback? onRecordOffline;

  /// Opens the Saved Takes library screen.
  final VoidCallback? onOpenTakes;

  /// Optional override for tests; defaults to true on iOS and Android.
  final bool? useQrScanner;

  /// Optional route observer that unmounts the QR camera while another route covers Pair.
  final RouteObserver<ModalRoute<void>>? routeObserver;

  /// Optional scanner controller override for tests.
  @visibleForTesting
  final MobileScannerController? scannerController;

  @override
  State<PairView> createState() => _PairViewState();
}

final class _PairViewState extends State<PairView>
    with RouteAware, WidgetsBindingObserver, PairScannerLifecycle<PairView> {
  final TextEditingController _urlController = TextEditingController();
  final GlobalKey _scannerHeroKey = GlobalKey();

  @override
  bool get showScanner =>
      widget.useQrScanner ??
      (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.android));

  @override
  RouteObserver<ModalRoute<void>>? get scannerRouteObserver =>
      widget.routeObserver;

  @override
  MobileScannerController? get injectedScannerController =>
      widget.scannerController;

  @override
  bool get isPairCompleted => widget.viewModel.state.isPaired;

  @override
  bool get isPairConnecting => widget.viewModel.state.isConnecting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.viewModel.addListener(rearmScannerIfIdle);
    syncScannerController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncRouteSubscription();
  }

  @override
  void didUpdateWidget(PairView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      oldWidget.viewModel.removeListener(rearmScannerIfIdle);
      widget.viewModel.addListener(rearmScannerIfIdle);
    }
    updateRouteObserver(oldWidget.routeObserver);
    if (oldWidget.useQrScanner != widget.useQrScanner ||
        oldWidget.scannerController != widget.scannerController) {
      syncScannerController();
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(rearmScannerIfIdle);
    disposeScannerLifecycle();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return StudioScaffold(
      maxContentWidth: size.width > size.height ? 820 : 560,
      header: PairHeader(
        onOpenSettings: () =>
            unawaited(navigateAfterScannerStop(widget.onOpenSettings)),
      ),
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) => PairContent(
          state: widget.viewModel.state,
          showScanner: showScanner,
          isScannerActive: isScannerRouteActive,
          scannerController: activeScannerController,
          scannerHeroKey: _scannerHeroKey,
          urlController: _urlController,
          onDetect: _handleDetect,
          onPairUrl: (url) => unawaited(_pairWith(url)),
          onReconnect: () => unawaited(_reconnect()),
          onRecordOffline: widget.onRecordOffline == null
              ? null
              : () =>
                    unawaited(navigateAfterScannerStop(widget.onRecordOffline)),
          onOpenTakes: widget.onOpenTakes == null
              ? null
              : () => unawaited(navigateAfterScannerStop(widget.onOpenTakes)),
        ),
      ),
    );
  }

  void _handleDetect(BarcodeCapture capture) {
    if (scanConsumed || widget.viewModel.state.isPaired) return;
    final raw = capture.barcodes.firstOrNull?.rawValue;
    if (raw == null || raw.isEmpty) return;
    scanConsumed = true;
    unawaited(_pairWith(raw));
  }

  Future<void> _pairWith(String raw) async {
    final ok = await widget.viewModel.pairWithUrl(raw);
    if (ok) {
      await navigateAfterScannerStop(widget.onPaired);
    } else {
      scanConsumed = false;
    }
  }

  Future<void> _reconnect() async {
    final ok = await widget.viewModel.reconnect();
    if (ok) {
      await navigateAfterScannerStop(widget.onPaired);
    }
  }
}

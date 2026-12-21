import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'pair_view_model.dart';

/// Pair screen: QR scanner on iOS, URL paste field on Windows, Reconnect,
/// standalone offline recording entry, and Saved Takes library button.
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

  /// Optional override for tests; defaults to true on iOS only.
  final bool? useQrScanner;

  @override
  State<PairView> createState() => _PairViewState();
}

final class _PairViewState extends State<PairView> {
  final TextEditingController _urlController = TextEditingController();
  bool _scanConsumed = false;

  @override
  void initState() {
    super.initState();
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void didUpdateWidget(PairView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
    }
  }

  void _onViewModelChanged() {
    // Re-arm the QR scanner once pairing ends and no attempt is in flight.
    final state = widget.viewModel.state;
    if (!state.isPaired && !state.isConnecting) {
      _scanConsumed = false;
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showScanner =
        widget.useQrScanner ??
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AImation Camera'),
        centerTitle: true,
        actions: <Widget>[
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: widget.onOpenSettings,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.viewModel,
        builder: (context, _) =>
            _buildBody(context, widget.viewModel.state, showScanner),
      ),
    );
  }

  Widget _buildBody(BuildContext context, PairState state, bool showScanner) {
    final saved = state.savedPairing;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showScanner) _buildScannerBox() else _buildPasteBox(state),
              const SizedBox(height: 20),
              const Text(
                'Open Record in AImation and point the phone at the code.',
                textAlign: TextAlign.center,
              ),
              if (state.errorMessage != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  state.errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.red),
                ),
              ],
              if (saved != null) ...<Widget>[
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: state.isConnecting
                      ? null
                      : () => unawaited(_reconnect()),
                  child: Text('Reconnect to ${saved.pcName}'),
                ),
                const SizedBox(height: 8),
                Text(
                  'Last link: ${saved.host}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: 20),
              OutlinedButton(
                key: const Key('pair.recordOffline'),
                onPressed: state.isConnecting ? null : widget.onRecordOffline,
                child: const Text('Record Offline (No PC)'),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                key: const Key('pair.savedTakes'),
                onPressed: state.isConnecting ? null : widget.onOpenTakes,
                child: Text('Saved Takes (${state.savedTakeCount})'),
              ),
              if (state.expiresDays case final days?
                  when days <= 3) ...<Widget>[
                const SizedBox(height: 16),
                Text(
                  'This app expires in $days days',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.amber),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScannerBox() {
    return Container(
      height: 220,
      decoration: BoxDecoration(
        color: Colors.black12,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blueGrey),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          MobileScanner(
            onDetect: (BarcodeCapture capture) {
              if (_scanConsumed || widget.viewModel.state.isPaired) return;
              final raw = capture.barcodes.firstOrNull?.rawValue;
              if (raw == null || raw.isEmpty) return;
              _scanConsumed = true;
              unawaited(_pairWith(raw));
            },
          ),
          const Text('scan the QR code'),
        ],
      ),
    );
  }

  Widget _buildPasteBox(PairState state) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.black12,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blueGrey),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text('scan the QR code', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          TextField(
            controller: _urlController,
            decoration: const InputDecoration(
              labelText: 'QR address',
              hintText: 'https://192.168.1.20:47613/?key=...&fp=...&v=1',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: state.isConnecting
                ? null
                : () => unawaited(_pairWith(_urlController.text)),
            child: Text(state.isConnecting ? 'Connecting...' : 'Pair'),
          ),
        ],
      ),
    );
  }

  Future<void> _pairWith(String raw) async {
    final ok = await widget.viewModel.pairWithUrl(raw);
    if (ok) {
      widget.onPaired();
    } else {
      _scanConsumed = false;
    }
  }

  Future<void> _reconnect() async {
    final ok = await widget.viewModel.reconnect();
    if (ok) {
      widget.onPaired();
    }
  }
}

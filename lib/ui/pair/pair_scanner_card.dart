import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/studio_tokens.dart';
import '../widgets/studio_buttons.dart';
import '../widgets/studio_card.dart';
import '../widgets/studio_pill.dart';
import '../widgets/viewfinder_frame.dart';
import 'pair_view_model.dart';

/// Maximized QR camera viewfinder hero for the Pair screen.
final class PairScannerHero extends StatelessWidget {
  /// Creates the QR scanner hero card.
  const PairScannerHero({
    super.key,
    required this.isActive,
    required this.controller,
    required this.onDetect,
  });

  /// Mounts [MobileScanner] only while Pair is the top-most route.
  final bool isActive;

  /// Active scanner controller.
  final MobileScannerController? controller;

  /// Barcode detection callback.
  final void Function(BarcodeCapture capture) onDetect;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    return ViewfinderFrame(
      reticleColor: tokens.accent,
      borderColor: tokens.border,
      bottomLeft: const StudioPill(
        label: 'Studio -> Record -> Phone',
        tone: StudioPillTone.hud,
        monospace: true,
        borderRadius: 8,
        fontSize: 10,
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              Color(0xFF1B2028),
              Color(0xFF101318),
              Color(0xFF16181F),
            ],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (isActive)
              MobileScanner(controller: controller, onDetect: onDetect),
            IgnorePointer(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 148,
                      height: 2,
                      decoration: BoxDecoration(
                        color: tokens.accentBright.withAlpha(0xB3),
                        borderRadius: BorderRadius.circular(2),
                        boxShadow: <BoxShadow>[
                          BoxShadow(
                            color: tokens.accentBright.withAlpha(0x80),
                            blurRadius: 12,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.hudGlass,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: tokens.hudBorder),
                      ),
                      child: Text(
                        'Point at the QR code in AImation',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Desktop URL paste fallback card shown when the native QR scanner is off.
final class PairPasteCard extends StatelessWidget {
  /// Creates the QR URL paste card.
  const PairPasteCard({
    super.key,
    required this.state,
    required this.urlController,
    required this.onPairUrl,
  });

  /// Current pair screen state.
  final PairState state;

  /// Input controller for the pasted QR URL.
  final TextEditingController urlController;

  /// Submits the pasted URL for pairing.
  final void Function(String url) onPairUrl;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    return StudioCard(
      padding: const EdgeInsets.all(14),
      backgroundColor: tokens.surface,
      borderColor: tokens.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.qr_code_scanner, size: 18, color: tokens.accentBright),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Point at the QR code in AImation',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    Text(
                      'Studio -> Record -> Phone',
                      style: tokens.mono(
                        fontSize: 11,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: urlController,
            decoration: const InputDecoration(
              labelText: 'QR address',
              hintText: 'https://192.168.1.20:47613/?key=...&fp=...&v=1',
            ),
          ),
          const SizedBox(height: 12),
          StudioActionButton(
            label: state.isConnecting ? 'Connecting...' : 'Pair',
            tone: StudioButtonTone.primary,
            onPressed: state.isConnecting
                ? null
                : () => onPairUrl(urlController.text),
          ),
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../widgets/studio_buttons.dart';
import '../widgets/studio_pill.dart';
import '../widgets/studio_status_banner.dart';
import 'pair_scanner_card.dart';
import 'pair_view_model.dart';

export 'pair_header.dart';

/// Direction A Pair screen body containing the QR hero, paste fallback, and CTAs.
final class PairContent extends StatelessWidget {
  /// Creates the pair screen body.
  const PairContent({
    super.key,
    required this.state,
    required this.showScanner,
    required this.isScannerActive,
    required this.scannerController,
    this.scannerHeroKey,
    required this.urlController,
    required this.onDetect,
    required this.onPairUrl,
    required this.onReconnect,
    required this.onRecordOffline,
    required this.onOpenTakes,
  });

  /// Current pair screen state.
  final PairState state;

  /// True when the native QR camera scanner should render instead of URL paste.
  final bool showScanner;

  /// True while the Pair route is top-most and the scanner should stay mounted.
  final bool isScannerActive;

  /// Active scanner controller when [showScanner] is true.
  final MobileScannerController? scannerController;

  /// Optional key preserving [PairScannerHero] state across layout changes.
  final Key? scannerHeroKey;

  /// Text controller for the desktop URL paste fallback.
  final TextEditingController urlController;

  /// Barcode detection callback forwarded to [MobileScanner].
  final void Function(BarcodeCapture capture) onDetect;

  /// Submits a pasted QR URL string.
  final void Function(String url) onPairUrl;

  /// Reconnects to the saved PC pairing.
  final VoidCallback onReconnect;

  /// Opens standalone offline recording mode, or null when unavailable.
  final VoidCallback? onRecordOffline;

  /// Opens Saved Takes library, or null when unavailable.
  final VoidCallback? onOpenTakes;

  @override
  Widget build(BuildContext context) {
    final scannerHero = PairScannerHero(
      key: scannerHeroKey,
      isActive: isScannerActive,
      controller: scannerController,
      onDetect: onDetect,
    );
    final pasteCard = PairPasteCard(
      state: state,
      urlController: urlController,
      onPairUrl: onPairUrl,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape =
            constraints.maxWidth >= 500 && constraints.maxHeight < 420;
        if (isLandscape) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                flex: 5,
                child: showScanner
                    ? scannerHero
                    : SingleChildScrollView(child: pasteCard),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 6,
                child: SingleChildScrollView(child: _buildActions()),
              ),
            ],
          );
        }
        if (showScanner && constraints.maxHeight >= 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: scannerHero),
              const SizedBox(height: 12),
              _buildActions(),
            ],
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showScanner)
                SizedBox(height: 210, child: scannerHero)
              else
                pasteCard,
              const SizedBox(height: 12),
              _buildActions(),
            ],
          ),
        );
      },
    );
  }

  Widget _buildActions() {
    final saved = state.savedPairing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (state.errorMessage case final error?) ...<Widget>[
          StudioStatusBanner(
            tone: StudioBannerTone.error,
            title: 'Pairing failed',
            message: error,
          ),
          const SizedBox(height: 10),
        ],
        if (saved != null) ...<Widget>[
          StudioActionButton(
            label: 'Reconnect to ${saved.pcName}',
            subtitle: 'Last link: ${saved.host}',
            tone: StudioButtonTone.primary,
            trailing: const Icon(
              Icons.arrow_forward,
              size: 18,
              color: Colors.white,
            ),
            onPressed: state.isConnecting ? null : onReconnect,
          ),
          const SizedBox(height: 10),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: StudioActionButton(
                key: const Key('pair.recordOffline'),
                label: 'Record Offline',
                subtitle: 'No PC needed',
                subtitleMonospace: false,
                onPressed: state.isConnecting || onRecordOffline == null
                    ? null
                    : onRecordOffline,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: StudioActionButton(
                key: const Key('pair.savedTakes'),
                label: 'Saved Takes (${state.savedTakeCount})',
                subtitle: '${state.savedTakeCount} local',
                onPressed: state.isConnecting || onOpenTakes == null
                    ? null
                    : onOpenTakes,
              ),
            ),
          ],
        ),
        if (state.expiresDays case final days? when days <= 3) ...<Widget>[
          const SizedBox(height: 10),
          Center(
            child: StudioPill(
              tone: StudioPillTone.warning,
              icon: Icons.schedule,
              label: 'This app expires in $days days',
              borderRadius: 10,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            ),
          ),
        ],
      ],
    );
  }
}

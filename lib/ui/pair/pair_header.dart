import 'package:material_ui/material_ui.dart';

import '../../data/camera_models.dart';
import '../theme/studio_tokens.dart';

/// Compact Studio brand header with app version metadata and Settings button.
final class PairHeader extends StatelessWidget {
  /// Creates the pair screen header.
  const PairHeader({super.key, required this.onOpenSettings});

  /// Called when the user taps the Settings gear button.
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final version = appVersion == '0.0.0-dev' ? '0.3.1' : appVersion;
    return Row(
      children: <Widget>[
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: tokens.accent,
            borderRadius: BorderRadius.circular(9),
          ),
          alignment: Alignment.center,
          child: const Text(
            'A',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'AImation Camera',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              Text(
                'v$version - proto $protocolVersion',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: tokens.mono(
                  fontSize: 10,
                  fontWeight: FontWeight.w400,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 48,
          height: 48,
          child: Material(
            color: tokens.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onOpenSettings,
              child: Tooltip(
                message: 'Settings',
                child: Icon(
                  Icons.settings_outlined,
                  size: 20,
                  color: tokens.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

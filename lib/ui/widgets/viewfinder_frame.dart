import 'package:material_ui/material_ui.dart';

import '../theme/studio_tokens.dart';
import 'viewfinder_hud_row.dart';

/// Rounded cinema viewfinder frame with corner reticles, optional rule-of-thirds
/// grid, recording accent border, and four corner HUD overlay slots.
final class ViewfinderFrame extends StatelessWidget {
  /// Creates a viewfinder frame wrapping [child].
  const ViewfinderFrame({
    super.key,
    required this.child,
    this.isRecording = false,
    this.showReticles = true,
    this.showGrid = false,
    this.reticleColor,
    this.borderColor,
    this.borderRadius = 16,
    this.overlayPadding = const EdgeInsets.all(10),
    this.topLeft,
    this.topRight,
    this.bottomLeft,
    this.bottomRight,
  });

  /// Camera preview texture, QR scanner, or fallback placeholder.
  final Widget child;

  /// Accents the border and corner reticles in [StudioTokens.danger] when true.
  final bool isRecording;

  /// Paints corner reticle brackets over the viewfinder when true.
  final bool showReticles;

  /// Paints a subtle rule-of-thirds composition grid when true.
  final bool showGrid;

  /// Optional reticle stroke color override.
  final Color? reticleColor;

  /// Optional outer frame border color override.
  final Color? borderColor;

  /// Outer frame corner radius in logical pixels.
  final double borderRadius;

  /// Inset applied to corner HUD overlay slots.
  final EdgeInsetsGeometry overlayPadding;

  /// Optional HUD widget placed in the top-left corner.
  final Widget? topLeft;

  /// Optional HUD widget placed in the top-right corner.
  final Widget? topRight;

  /// Optional HUD widget placed in the bottom-left corner.
  final Widget? bottomLeft;

  /// Optional HUD widget placed in the bottom-right corner.
  final Widget? bottomRight;

  @override
  Widget build(BuildContext context) {
    final tokens = StudioTokens.of(context);
    final resolvedBorder =
        borderColor ??
        (isRecording ? tokens.danger.withAlpha(0xB3) : tokens.border);
    final resolvedReticle =
        reticleColor ?? (isRecording ? tokens.danger : tokens.accentBright);
    final hasTop = topLeft != null || topRight != null;
    final hasBottom = bottomLeft != null || bottomRight != null;

    return Container(
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: resolvedBorder, width: isRecording ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          child,
          if (showReticles || showGrid)
            IgnorePointer(
              child: CustomPaint(
                painter: _ViewfinderOverlayPainter(
                  showReticles: showReticles,
                  showGrid: showGrid,
                  reticleColor: resolvedReticle,
                  gridColor: Colors.white.withAlpha(0x24),
                ),
              ),
            ),
          if (hasTop || hasBottom)
            Padding(
              padding: overlayPadding,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxHeight < 40) {
                    return const SizedBox.shrink();
                  }
                  if (constraints.maxHeight < 84) {
                    final row = hasTop
                        ? ViewfinderHudRow(left: topLeft, right: topRight)
                        : ViewfinderHudRow(
                            left: bottomLeft,
                            right: bottomRight,
                          );
                    return Align(alignment: Alignment.topCenter, child: row);
                  }
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      if (hasTop)
                        ViewfinderHudRow(left: topLeft, right: topRight)
                      else
                        const SizedBox.shrink(),
                      if (hasBottom)
                        ViewfinderHudRow(left: bottomLeft, right: bottomRight)
                      else
                        const SizedBox.shrink(),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

final class _ViewfinderOverlayPainter extends CustomPainter {
  const _ViewfinderOverlayPainter({
    required this.showReticles,
    required this.showGrid,
    required this.reticleColor,
    required this.gridColor,
  });

  final bool showReticles;
  final bool showGrid;
  final Color reticleColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (showGrid) {
      _paintGrid(canvas, size);
    }
    if (showReticles) {
      _paintReticles(canvas, size);
    }
  }

  void _paintGrid(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.75
      ..style = PaintingStyle.stroke;

    final thirdW = size.width / 3;
    final thirdH = size.height / 3;
    canvas.drawLine(Offset(thirdW, 0), Offset(thirdW, size.height), paint);
    canvas.drawLine(
      Offset(thirdW * 2, 0),
      Offset(thirdW * 2, size.height),
      paint,
    );
    canvas.drawLine(Offset(0, thirdH), Offset(size.width, thirdH), paint);
    canvas.drawLine(
      Offset(0, thirdH * 2),
      Offset(size.width, thirdH * 2),
      paint,
    );
  }

  void _paintReticles(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = reticleColor
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    const inset = 10.0;
    const arm = 14.0;
    if (size.width < (inset + arm) * 2 || size.height < (inset + arm) * 2) {
      return;
    }

    final left = inset;
    final top = inset;
    final right = size.width - inset;
    final bottom = size.height - inset;

    final path = Path()
      ..moveTo(left, top + arm)
      ..lineTo(left, top)
      ..lineTo(left + arm, top)
      ..moveTo(right - arm, top)
      ..lineTo(right, top)
      ..lineTo(right, top + arm)
      ..moveTo(left, bottom - arm)
      ..lineTo(left, bottom)
      ..lineTo(left + arm, bottom)
      ..moveTo(right - arm, bottom)
      ..lineTo(right, bottom)
      ..lineTo(right, bottom - arm);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ViewfinderOverlayPainter oldDelegate) {
    return oldDelegate.showReticles != showReticles ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.reticleColor != reticleColor ||
        oldDelegate.gridColor != gridColor;
  }
}

import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:aimation_camera/ui/theme/studio_tokens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'StudioTokens.of returns StudioTokens.dark fallback when no extension is registered',
    (WidgetTester tester) async {
      late StudioTokens resolved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) {
              resolved = StudioTokens.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(resolved.canvas, const Color(0xFF141416));
      expect(resolved.surface, const Color(0xFF1E1E20));
      expect(resolved.accent, const Color(0xFF3B82F6));
      expect(resolved.hudGlass, const Color(0xB8141416));
      expect(resolved.hudBorder, const Color(0x24FFFFFF));
    },
  );

  testWidgets(
    'StudioTheme.dark registers StudioTokens and uses calm monochrome dark surfaces',
    (WidgetTester tester) async {
      late StudioTokens resolved;
      late ThemeData theme;
      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: Builder(
            builder: (context) {
              theme = Theme.of(context);
              resolved = StudioTokens.of(context);
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );

      expect(theme.scaffoldBackgroundColor, const Color(0xFF141416));
      expect(theme.colorScheme.primary, const Color(0xFF3B82F6));
      expect(theme.colorScheme.surface, const Color(0xFF1E1E20));
      expect(theme.colorScheme.error, const Color(0xFFEF4444));
      expect(theme.dialogTheme.backgroundColor, const Color(0xFF252528));
      expect(resolved, StudioTokens.dark);
    },
  );

  test('StudioTokens copyWith and lerp interpolate every color token', () {
    const base = StudioTokens.dark;
    final shifted = base.copyWith(
      canvas: const Color(0xFFFFFFFF),
      surface: const Color(0xFFFFFFFF),
      surfaceElevated: const Color(0xFFFFFFFF),
      surfaceRaised: const Color(0xFFFFFFFF),
      border: const Color(0xFFFFFFFF),
      borderSubtle: const Color(0xFFFFFFFF),
      textPrimary: const Color(0xFF000000),
      textSecondary: const Color(0xFF000000),
      textMuted: const Color(0xFF000000),
      accent: const Color(0xFF000000),
      accentBright: const Color(0xFF000000),
      danger: const Color(0xFF000000),
      dangerSurface: const Color(0xFF000000),
      dangerBorder: const Color(0xFF000000),
      dangerText: const Color(0xFF000000),
      success: const Color(0xFF000000),
      warning: const Color(0xFF000000),
      depth: const Color(0xFF000000),
      depthSurface: const Color(0xFF000000),
      depthText: const Color(0xFF000000),
      hudGlass: const Color(0xFFFFFFFF),
      hudBorder: const Color(0xFFFFFFFF),
    );

    final atStart = base.lerp(shifted, 0.0);
    final atMid = base.lerp(shifted, 0.5);
    final atEnd = base.lerp(shifted, 1.0);
    final unchanged = base.lerp(null, 0.5);

    expect(unchanged, same(base));
    expect(atStart.canvas, base.canvas);
    expect(atEnd.canvas, const Color(0xFFFFFFFF));
    expect(atMid.canvas, Color.lerp(base.canvas, shifted.canvas, 0.5));
    expect(atMid.accent, Color.lerp(base.accent, shifted.accent, 0.5));
    expect(atMid.depthText, Color.lerp(base.depthText, shifted.depthText, 0.5));
    expect(atMid.hudBorder, Color.lerp(base.hudBorder, shifted.hudBorder, 0.5));
  });

  test('monoStyle and StudioTokens.mono set monospace and tabular figures', () {
    final style = monoStyle(
      fontSize: 13,
      fontWeight: FontWeight.w700,
      color: const Color(0xFF4CC2FF),
    );
    expect(style.fontFamily, 'monospace');
    expect(style.fontSize, 13);
    expect(style.fontWeight, FontWeight.w700);
    expect(style.color, const Color(0xFF4CC2FF));
    expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));

    final tokenMono = StudioTokens.dark.mono(fontSize: 11);
    expect(tokenMono.fontFamily, 'monospace');
    expect(tokenMono.color, StudioTokens.dark.textPrimary);
    expect(
      tokenMono.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
  });
}

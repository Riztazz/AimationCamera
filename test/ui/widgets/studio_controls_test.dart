import 'package:aimation_camera/ui/live/live_sections.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:aimation_camera/ui/widgets/studio_buttons.dart';
import 'package:aimation_camera/ui/widgets/studio_pill.dart';
import 'package:aimation_camera/ui/widgets/studio_scaffold.dart';
import 'package:aimation_camera/ui/widgets/studio_status_banner.dart';
import 'package:aimation_camera/ui/widgets/studio_toggle_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) {
  return MaterialApp(theme: StudioTheme.dark(), home: child);
}

void main() {
  testWidgets(
    'StudioPill and StudioOptionStrip handle selection and disabled state',
    (WidgetTester tester) async {
      String? picked;
      await tester.pumpWidget(
        _wrap(
          StudioScaffold(
            body: Column(
              children: <Widget>[
                const StudioPill(
                  label: 'DESKTOP',
                  tone: StudioPillTone.hud,
                  dotColor: Color(0xFF22C55E),
                ),
                const SizedBox(height: 8),
                StudioOptionStrip<String>(
                  label: 'Shutter',
                  selected: '1/250',
                  onSelected: (v) => picked = v,
                  options: const <StudioOptionItem<String>>[
                    StudioOptionItem<String>(value: 'auto', label: 'Auto'),
                    StudioOptionItem<String>(value: '1/250', label: '1/250'),
                    StudioOptionItem<String>(
                      key: Key('chip.500'),
                      value: '1/500',
                      label: '1/500',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const StudioOptionStrip<String>(
                  label: 'Locked',
                  selected: 'a',
                  onSelected: null,
                  options: <StudioOptionItem<String>>[
                    StudioOptionItem<String>(value: 'a', label: 'LockedA'),
                    StudioOptionItem<String>(value: 'b', label: 'LockedB'),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('DESKTOP'), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('chip.500'))).height,
        greaterThanOrEqualTo(44),
      );
      await tester.tap(find.text('1/500'));
      expect(picked, '1/500');
      await tester.tap(find.text('LockedB'));
      expect(picked, '1/500');
    },
  );

  testWidgets('StudioStatusBanner renders all tones, progress, and action', (
    WidgetTester tester,
  ) async {
    var actionCalls = 0;
    await tester.pumpWidget(
      _wrap(
        StudioScaffold(
          body: SingleChildScrollView(
            child: Column(
              children: <Widget>[
                const StudioStatusBanner(
                  tone: StudioBannerTone.error,
                  title: 'Link error',
                  message: 'Certificate mismatch',
                  fix: 'Scan the QR code again.',
                ),
                const SizedBox(height: 8),
                const StudioStatusBanner(
                  tone: StudioBannerTone.warning,
                  title: 'Cert expires in 3 days',
                ),
                const SizedBox(height: 8),
                StudioStatusBanner(
                  tone: StudioBannerTone.upload,
                  title: 'Uploading walk_01',
                  trailingLabel: '64%',
                  progress: 0.64,
                  actionLabel: 'Cancel',
                  actionKey: const Key('banner.cancel'),
                  onAction: () => actionCalls++,
                ),
                const SizedBox(height: 8),
                const StudioStatusBanner(
                  tone: StudioBannerTone.success,
                  title: 'Saved locally',
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('Certificate mismatch'), findsOneWidget);
    expect(find.text('Scan the QR code again.'), findsOneWidget);
    expect(find.text('64%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byKey(const Key('banner.cancel')));
    expect(actionCalls, 1);
  });

  testWidgets(
    'StudioToggleRow, StudioActionButton, and StudioShutterButton interact cleanly',
    (WidgetTester tester) async {
      var toggled = false;
      var primaryTaps = 0;
      var shutterTaps = 0;

      await tester.pumpWidget(
        _wrap(
          StudioScaffold(
            body: Column(
              children: <Widget>[
                StudioToggleRow(
                  key: const Key('toggle.depth'),
                  title: 'LiDAR depth',
                  subtitle: 'Caps 1080p60 to 1080p30',
                  value: false,
                  onChanged: (v) => toggled = v,
                ),
                const SizedBox(height: 8),
                StudioActionButton(
                  key: const Key('btn.primary'),
                  label: 'Reconnect to DESKTOP',
                  subtitle: '192.168.1.20:47613',
                  tone: StudioButtonTone.primary,
                  onPressed: () => primaryTaps++,
                ),
                const SizedBox(height: 8),
                const StudioActionButton(
                  label: 'Outline',
                  tone: StudioButtonTone.accentOutline,
                  onPressed: null,
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: <Widget>[
                    StudioShutterButton(
                      key: const Key('shutter.idle'),
                      isRecording: false,
                      onPressed: () => shutterTaps++,
                    ),
                    StudioShutterButton(
                      key: const Key('shutter.rec'),
                      isRecording: true,
                      onPressed: () => shutterTaps++,
                    ),
                    StudioShutterButton(
                      key: const Key('shutter.busy'),
                      isRecording: false,
                      isBusy: true,
                      onPressed: () => shutterTaps++,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byKey(const Key('toggle.depth'))).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester.getSize(find.byKey(const Key('btn.primary'))).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text('LiDAR depth'));
      expect(toggled, isTrue);

      await tester.tap(find.byKey(const Key('btn.primary')));
      expect(primaryTaps, 1);

      await tester.tap(find.byKey(const Key('shutter.idle')));
      await tester.tap(find.byKey(const Key('shutter.rec')));
      await tester.tap(find.byKey(const Key('shutter.busy')));
      expect(shutterTaps, 2);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    },
  );

  testWidgets(
    'StudioOptionStrip, StudioActionButton, LiveTogglePill emit single semantics labels and StudioToggleRow excludes Switch from keyboard focus',
    (WidgetTester tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        var toggleA = false;
        var toggleB = true;

        await tester.pumpWidget(
          _wrap(
            StudioScaffold(
              body: Column(
                children: <Widget>[
                  StudioOptionStrip<String>(
                    label: 'Shutter',
                    selected: '1/250',
                    onSelected: (_) {},
                    options: const <StudioOptionItem<String>>[
                      StudioOptionItem<String>(
                        key: Key('sem.chip'),
                        value: '1/250',
                        label: '1/250',
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  StudioActionButton(
                    key: const Key('sem.btnSimple'),
                    label: 'Settings',
                    onPressed: () {},
                  ),
                  const SizedBox(height: 8),
                  StudioActionButton(
                    key: const Key('sem.btnSub'),
                    label: 'Reconnect',
                    subtitle: '192.168.1.20',
                    onPressed: () {},
                  ),
                  const SizedBox(height: 8),
                  LiveTogglePill(
                    key: const Key('sem.pill'),
                    label: 'Torch',
                    icon: Icons.flashlight_off,
                    active: false,
                    activeFill: Colors.amber,
                    activeBorder: Colors.amber,
                    activeForeground: Colors.amber,
                    onPressed: () {},
                  ),
                  const SizedBox(height: 8),
                  StudioToggleRow(
                    key: const Key('sem.toggleA'),
                    title: 'Row A',
                    value: toggleA,
                    onChanged: (v) => toggleA = v,
                  ),
                  StudioToggleRow(
                    key: const Key('sem.toggleB'),
                    title: 'Row B',
                    value: toggleB,
                    onChanged: (v) => toggleB = v,
                  ),
                ],
              ),
            ),
          ),
        );

        expect(
          tester.getSemantics(find.byKey(const Key('sem.chip'))).label,
          '1/250',
        );
        expect(
          tester.getSemantics(find.byKey(const Key('sem.btnSimple'))).label,
          'Settings',
        );
        expect(
          tester.getSemantics(find.byKey(const Key('sem.btnSub'))).label,
          'Reconnect\n192.168.1.20',
        );
        expect(
          tester.getSemantics(find.byKey(const Key('sem.pill'))).label,
          'Torch',
        );

        final switchInRowA = find.descendant(
          of: find.byKey(const Key('sem.toggleA')),
          matching: find.byType(Switch),
        );
        final excludeFocus = tester.widget<ExcludeFocus>(
          find
              .ancestor(of: switchInRowA, matching: find.byType(ExcludeFocus))
              .first,
        );
        expect(excludeFocus.excluding, isTrue);

        final rowAFocus = Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(const Key('sem.toggleA')),
              matching: find.text('Row A'),
            ),
          ),
        );
        final rowBFocus = Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(const Key('sem.toggleB')),
              matching: find.text('Row B'),
            ),
          ),
        );
        rowAFocus.requestFocus();
        await tester.pump();
        expect(rowAFocus.hasFocus, isTrue);
        rowAFocus.nextFocus();
        await tester.pump();
        expect(
          rowBFocus.hasFocus,
          isTrue,
          reason: 'Tab advances directly to Row B with one focus stop per row',
        );
      } finally {
        semanticsHandle.dispose();
      }
    },
  );
}

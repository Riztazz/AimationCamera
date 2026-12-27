import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:aimation_camera/ui/widgets/studio_buttons.dart';
import 'package:aimation_camera/ui/widgets/studio_card.dart';
import 'package:aimation_camera/ui/widgets/studio_pill.dart';
import 'package:aimation_camera/ui/widgets/studio_scaffold.dart';
import 'package:aimation_camera/ui/widgets/studio_telemetry_strip.dart';
import 'package:aimation_camera/ui/widgets/viewfinder_frame.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child, {TextScaler? textScaler}) {
  return MaterialApp(
    theme: StudioTheme.dark(),
    home: textScaler == null
        ? child
        : Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child,
            ),
          ),
  );
}

Widget _sampleStudioScreen() {
  return StudioScaffold(
    title: 'AImation Camera',
    subtitle: 'v0.3.1 - proto 3',
    body: const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(
          child: ViewfinderFrame(
            isRecording: true,
            showGrid: true,
            topLeft: StudioPill(
              label: 'REC 00:14',
              tone: StudioPillTone.danger,
              filled: true,
              dotColor: Colors.white,
              monospace: true,
            ),
            topRight: StudioPill(
              label: 'LiDAR 15Hz',
              tone: StudioPillTone.depth,
              filled: true,
              monospace: true,
            ),
            bottomLeft: StudioPill(
              label: '1080p30 - 18.4 Mbps',
              monospace: true,
            ),
            bottomRight: StudioPill(label: '1/250 - ISO 320', monospace: true),
            child: ColoredBox(color: Color(0xFF101318)),
          ),
        ),
        SizedBox(height: 8),
        StudioTelemetryStrip(
          statusText: 'Recording to DESKTOP',
          trailingText: 'H.264 High - 1s GOP',
          metrics: <StudioTelemetryMetric>[
            StudioTelemetryMetric(label: 'Streams', value: 'K+IMU+D'),
            StudioTelemetryMetric(label: 'Drops', value: '0 - 0.0s'),
            StudioTelemetryMetric(label: 'Battery', value: '84%'),
            StudioTelemetryMetric(label: 'Thermal', value: 'Cool'),
          ],
        ),
      ],
    ),
    bottomDock: Row(
      children: <Widget>[
        Expanded(
          child: StudioActionButton(label: 'Settings', onPressed: () {}),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StudioActionButton(label: 'Takes (3)', onPressed: () {}),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: StudioActionButton(
            label: 'Disconnect',
            tone: StudioButtonTone.danger,
            onPressed: () {},
          ),
        ),
      ],
    ),
  );
}

void main() {
  final viewports = <(String, Size, double)>[
    ('Android Compact 360x780', const Size(360, 780), 1.0),
    ('iPhone 16 Pro 393x852', const Size(393, 852), 1.0),
    ('Landscape 852x393', const Size(852, 393), 1.0),
    ('Large text scale 1.8 on 360x780', const Size(360, 780), 1.8),
  ];

  for (final (name, size, scale) in viewports) {
    testWidgets('StudioScaffold renders with zero overflow on $name', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late double effectiveScale;
      await tester.pumpWidget(
        _wrap(
          StudioScaffold(
            padding: EdgeInsets.zero,
            maxContentWidth: null,
            body: Builder(
              builder: (inner) {
                effectiveScale = MediaQuery.textScalerOf(inner).scale(10) / 10;
                return _sampleStudioScreen();
              },
            ),
          ),
          textScaler: TextScaler.linear(scale),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(effectiveScale, lessThanOrEqualTo(1.35));
      expect(effectiveScale, greaterThanOrEqualTo(1.0));
      expect(find.text('REC 00:14'), findsOneWidget);
      expect(find.text('LiDAR 15Hz'), findsOneWidget);
      expect(find.text('Recording to DESKTOP'), findsOneWidget);
      expect(find.text('K+IMU+D'), findsOneWidget);
    });
  }

  testWidgets(
    'StudioCard and StudioSectionGroup render header, dividers, and tap',
    (WidgetTester tester) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrap(
          StudioScaffold(
            body: Column(
              children: <Widget>[
                StudioCard(
                  onTap: () => tapped = true,
                  child: const Text('Hardware Probe'),
                ),
                const SizedBox(height: 12),
                const StudioSectionGroup(
                  title: 'This Phone Sends',
                  children: <Widget>[Text('Row One'), Text('Row Two')],
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('THIS PHONE SENDS'), findsOneWidget);
      expect(find.byType(Divider), findsOneWidget);
      await tester.tap(find.text('Hardware Probe'));
      expect(tapped, isTrue);
    },
  );

  testWidgets(
    'ViewfinderFrame degrades cleanly without RenderFlex overflow at tight heights',
    (WidgetTester tester) async {
      for (final scale in const <double>[1.0, 1.35]) {
        for (final height in const <double>[110, 80, 60, 30]) {
          await tester.pumpWidget(
            _wrap(
              Scaffold(
                body: SizedBox(
                  width: 320,
                  height: height,
                  child: const ViewfinderFrame(
                    topLeft: StudioPill(label: 'OFFLINE', monospace: true),
                    topRight: StudioPill(label: '50.0 GB', monospace: true),
                    bottomLeft: StudioPill(
                      label: '1080p60 - 24.0M',
                      monospace: true,
                    ),
                    bottomRight: StudioPill(
                      label: '1/250 - ISO 320 - LOCK',
                      monospace: true,
                    ),
                    child: ColoredBox(color: Color(0xFF101318)),
                  ),
                ),
              ),
              textScaler: TextScaler.linear(scale),
            ),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'height=$height scale=$scale produces zero overflow',
          );
          if (height >= 106) {
            expect(find.text('OFFLINE'), findsOneWidget);
            expect(find.text('1/250 - ISO 320 - LOCK'), findsOneWidget);
          } else if (height >= 64) {
            expect(find.text('OFFLINE'), findsOneWidget);
            expect(find.text('1/250 - ISO 320 - LOCK'), findsNothing);
          } else if (height < 56) {
            expect(find.text('OFFLINE'), findsNothing);
          }
        }
      }
    },
  );
}

import 'dart:typed_data';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/probe_repository.dart';
import 'package:aimation_camera/ui/probe/probe_view.dart';
import 'package:aimation_camera/ui/probe/probe_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

final class _FakeGateway implements ProbeGateway {
  bool failShare = false;

  @override
  Future<Result<String>> runNativeProbe() async =>
      const Ok<String>('{"model":"iPhone16,2"}');

  @override
  Future<Result<int>> hostClockNs() async => const Ok<int>(1000000000);

  @override
  Stream<ProbeFrame> streamProbeFrames(int frameCount, int frameBytes) async* {
    final payload = Uint8List(frameBytes);
    for (var i = 0; i < frameCount; i++) {
      yield ProbeFrame(seq: i, timestampNs: i * 16666667, payload: payload);
    }
  }

  @override
  Future<Result<String>> saveProbeReport(String json) async =>
      const Ok<String>('Documents/probe.json');

  @override
  Future<Result<void>> shareProbeFile(String path) async => failShare
      ? const Err<void>(
          id: 'probe.share',
          message: 'Share sheet cancelled.',
          fix: 'Try again.',
        )
      : const Ok<void>(null);
}

void main() {
  testWidgets(
    'ProbeView renders idle, runs probe, displays JSON, and surfaces share errors with zero overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final gateway = _FakeGateway()..failShare = true;
      final repo = ProbeRepository(
        gateway: gateway,
        channelFrameCount: 4,
        channelFrameBytes: 512,
        clockBurstCount: 3,
        clockDriftDelay: const Duration(milliseconds: 5),
      );
      final vm = ProbeViewModel(repository: repo);
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: ProbeView(viewModel: vm),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('AImation Camera Probe (C1)'), findsOneWidget);
      expect(find.text('Run Probe'), findsOneWidget);
      expect(find.textContaining('Tap Run Probe'), findsOneWidget);

      await tester.runAsync(() => vm.runProbe());
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Probe report saved'), findsOneWidget);
      expect(find.text('Documents/probe.json'), findsOneWidget);
      expect(find.text('Share JSON'), findsOneWidget);
      expect(find.text('Copy JSON'), findsOneWidget);

      await tester.tap(find.text('Share JSON'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Share failed'), findsOneWidget);
      expect(find.text('Share sheet cancelled.'), findsOneWidget);
    },
  );
}

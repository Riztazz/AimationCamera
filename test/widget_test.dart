import 'package:aimation_camera/data/probe_repository.dart';
import 'package:aimation_camera/ui/probe/probe_view.dart';
import 'package:aimation_camera/ui/probe/probe_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('ProbeView runs probe and displays JSON and Share button', (
    WidgetTester tester,
  ) async {
    final repo = ProbeRepository(
      gateway: FakeProbeGateway(),
      channelFrameCount: 5,
      channelFrameBytes: 512,
      clockBurstCount: 5,
      clockDriftDelay: const Duration(milliseconds: 10),
    );
    final vm = ProbeViewModel(repository: repo);

    await tester.pumpWidget(MaterialApp(home: ProbeView(viewModel: vm)));

    expect(
      find.text('Run Probe'),
      findsOneWidget,
      reason: 'idle screen shows Run Probe button',
    );
    expect(
      find.text('Share JSON'),
      findsNothing,
      reason: 'Share button is hidden before a run',
    );

    await tester.runAsync(() async {
      await vm.runProbe();
    });
    await tester.pump();

    expect(
      find.text('Share JSON'),
      findsOneWidget,
      reason: 'Share button appears once JSON is saved',
    );
    expect(
      find.text('Copy JSON'),
      findsOneWidget,
      reason: 'Copy button appears once JSON is ready',
    );
    expect(
      find.textContaining('encoder4k60'),
      findsOneWidget,
      reason: 'rendered JSON text includes encoder4k60 section',
    );
    vm.dispose();
  });
}

import 'dart:io';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/takes/takes_view.dart';
import 'package:aimation_camera/ui/takes/takes_view_model.dart';
import 'package:aimation_camera/ui/widgets/studio_buttons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

void _seedTake(
  TakeStoreRepository repo,
  String takeId, {
  required bool complete,
  int frames = 10,
}) {
  repo.store.startTake(
    takeId,
    lens: 'back-wide',
    facing: 'back',
    sensorOrientationDeg: 90,
    widthPx: 1920,
    heightPx: 1080,
    fps: 60,
    isLive: false,
  );
  for (var i = 1; i <= frames; i++) {
    repo.store.record(
      pl.FrameHeader(
        kind: i == 1 ? pl.FrameKind.key : pl.FrameKind.delta,
        flags: pl.FrameFlag.recorded,
        seq: i,
        frameIndex: i - 1,
        captureTimeNs: i * 16666667,
        exposureNs: 4000000,
        iso: 320.0,
        lensPosition: 0.5,
        fx: 1400.0,
        fy: 1400.0,
        cx: 960.0,
        cy: 540.0,
        zoom: 1.0,
        widthPx: 1920,
        heightPx: 1080,
        gravity: (0.0, -1.0, 0.0),
        rotationRateRadPerS: (0.0, 0.0, 0.0),
        payloadBytes: 4096,
      ),
      Uint8List(4096),
    );
  }
  repo.store.finishTake(takeId, complete: complete);
}

void main() {
  testWidgets(
    'TakesView lists Complete and Interrupted takes, confirms Delete, and runs 1-click upload with pause/resume and Saved auto-delete',
    (WidgetTester tester) async {
      final dir = Directory.systemTemp.createTempSync('aimcam_takes_view_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      _seedTake(takeStore, 'take-complete', complete: true);
      _seedTake(takeStore, 'take-interrupted', complete: false);

      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);

      final vm = TakesViewModel(
        takeStore: takeStore,
        link: link,
        camera: camera,
      );
      addTearDown(vm.dispose);

      await tester.pumpWidget(MaterialApp(home: TakesView(viewModel: vm)));

      expect(find.text('take-complete'), findsOneWidget);
      expect(find.text('take-interrupted'), findsOneWidget);
      expect(find.text('Complete'), findsOneWidget);
      expect(find.text('Interrupted'), findsOneWidget);

      // Upload is disabled while unlinked.
      final uploadBtnOffline = tester.widget<StudioActionButton>(
        find.byKey(const Key('takes.upload.take-complete')),
      );
      expect(uploadBtnOffline.onPressed, isNull);

      // Connect link -> Upload enables.
      await link.connect(
        PairingRecord(
          address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=3',
          pcName: 'PC',
          host: '192.168.1.20',
          key: 'k',
          fingerprint: 'a' * 64,
        ),
        const <String, Object?>{},
      );
      await tester.pump();
      final uploadBtnOnline = tester.widget<StudioActionButton>(
        find.byKey(const Key('takes.upload.take-complete')),
      );
      expect(uploadBtnOnline.onPressed, isNotNull);

      // 1-click Upload -> sends uploadRequest, pauses streaming, shows progress card.
      await tester.tap(find.byKey(const Key('takes.upload.take-complete')));
      await tester.pump();
      expect(link.sentUploadRequests, <String>['take-complete']);
      expect(camera.streamingPaused, isTrue);
      expect(find.byKey(const Key('takes.uploadingCard')), findsOneWidget);

      link.emit(
        const LinkUploadStarted(take: 'take-complete', ackSeq: 0, totalSeq: 10),
      );
      link.emit(
        const LinkUploadProgress(
          take: 'take-complete',
          ackSeq: 5,
          totalSeq: 10,
        ),
      );
      await tester.pump();
      expect(find.textContaining('50%'), findsOneWidget);

      // PC confirms Saved -> auto-deletes take and resumes camera streaming.
      link.emit(const LinkSaved('take-complete', cmdId: 5));
      await tester.pump();
      expect(camera.streamingPaused, isFalse);
      expect(find.text('take-complete'), findsNothing);
      expect(takeStore.manifestFor('take-complete'), isNull);

      // Delete confirmation dialog on remaining interrupted take.
      await tester.tap(find.byKey(const Key('takes.delete.take-interrupted')));
      await tester.pumpAndSettle();
      expect(find.text('Delete take?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('take-interrupted'), findsOneWidget);

      await tester.tap(find.byKey(const Key('takes.delete.take-interrupted')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('take-interrupted'), findsNothing);
      expect(find.text('No saved takes on this phone.'), findsOneWidget);
    },
  );

  testWidgets('TakesView Cancel aborts active upload and resumes streaming', (
    WidgetTester tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('aimcam_takes_cancel_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final takeStore = TakeStoreRepository.open(takesDir: dir);
    addTearDown(takeStore.close);
    _seedTake(takeStore, 'take-abort', complete: true);

    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    addTearDown(camera.dispose);
    final link = FakeLinkClient();
    addTearDown(link.dispose);
    await link.connect(
      PairingRecord(
        address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=2',
        pcName: 'PC',
        host: '192.168.1.20',
        key: 'k',
        fingerprint: 'a' * 64,
      ),
      const <String, Object?>{},
    );

    final vm = TakesViewModel(takeStore: takeStore, link: link, camera: camera);
    addTearDown(vm.dispose);

    await tester.pumpWidget(MaterialApp(home: TakesView(viewModel: vm)));

    await tester.tap(find.byKey(const Key('takes.upload.take-abort')));
    await tester.pump();
    expect(camera.streamingPaused, isTrue);

    await tester.tap(find.byKey(const Key('takes.cancelUpload')));
    await tester.pump();
    expect(link.sentUploadAborts, <String>['take-abort']);
    expect(camera.streamingPaused, isFalse);
    expect(find.byKey(const Key('takes.uploadingCard')), findsNothing);
  });

  test('TakesViewModel ignores trailing LinkUploadProgress when idle or for another take', () async {
    final dir = Directory.systemTemp.createTempSync('aimcam_takes_ack_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final takeStore = TakeStoreRepository.open(takesDir: dir);
    addTearDown(takeStore.close);
    _seedTake(takeStore, 'take-a', complete: true);
    _seedTake(takeStore, 'take-b', complete: true);

    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    addTearDown(camera.dispose);
    final link = FakeLinkClient();
    addTearDown(link.dispose);
    final vm = TakesViewModel(takeStore: takeStore, link: link, camera: camera);
    addTearDown(vm.dispose);

    // Trailing progress while idle must NOT resurrect stuck uploading state.
    link.emit(
      const LinkUploadProgress(take: 'take-a', ackSeq: 10, totalSeq: 10),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.isUploading, isFalse);
    expect(vm.state.uploadingTake, isNull);

    // Progress for a different take during active upload is ignored.
    link.emit(const LinkUploadStarted(take: 'take-a', ackSeq: 0, totalSeq: 10));
    link.emit(
      const LinkUploadProgress(take: 'take-b', ackSeq: 9, totalSeq: 10),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.uploadingTake, 'take-a');
    expect(vm.state.uploadAckSeq, 0);

    // Matching take updates progress cleanly.
    link.emit(
      const LinkUploadProgress(take: 'take-a', ackSeq: 6, totalSeq: 10),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.uploadAckSeq, 6);

    // After Saved clears upload state, another trailing progress is ignored.
    link.emit(const LinkSaved('take-a', cmdId: 2));
    link.emit(
      const LinkUploadProgress(take: 'take-a', ackSeq: 10, totalSeq: 10),
    );
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.isUploading, isFalse);
    expect(vm.state.uploadingTake, isNull);
  });
}

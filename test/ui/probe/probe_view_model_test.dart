import 'dart:convert';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/probe_repository.dart';
import 'package:aimation_camera/ui/probe/probe_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

final class _FailingNativeGateway implements ProbeGateway {
  int shareCalls = 0;

  @override
  Future<Result<String>> runNativeProbe() async => const Err<String>(
    id: 'probe.native',
    message: 'camera denied',
    fix: 'allow camera',
  );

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
  Future<Result<void>> shareProbeFile(String path) async {
    shareCalls++;
    return const Ok<void>(null);
  }
}

void main() {
  test(
    'ProbeViewModel completes with merged JSON when native step fails',
    () async {
      final gateway = _FailingNativeGateway();
      final repo = ProbeRepository(
        gateway: gateway,
        channelFrameCount: 10,
        channelFrameBytes: 1024,
        clockBurstCount: 5,
        clockDriftDelay: const Duration(milliseconds: 20),
      );
      final vm = ProbeViewModel(repository: repo);

      await vm.runProbe();

      final state = vm.state;
      expect(state, isA<ProbeDone>(), reason: 'probe finishes even on error');
      final done = state as ProbeDone;
      final parsed = jsonDecode(done.json) as Map<String, Object?>;
      expect(
        parsed['nativeError'],
        'probe.native: camera denied',
        reason: 'native failure is recorded inside the JSON',
      );
      final channel = parsed['channel']! as Map<String, Object?>;
      expect(
        channel['framesReceived'],
        10,
        reason: 'background isolate received all 10 frames',
      );
      expect(channel['framesLost'], 0, reason: 'no frames lost in fake stream');
      expect(
        done.savedPath,
        'Documents/probe.json',
        reason: 'saved path is exposed for the share button',
      );

      await vm.shareReport();
      expect(gateway.shareCalls, 1, reason: 'share delegates to gateway');
      vm.dispose();
    },
  );
}

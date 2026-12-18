import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../core/result.dart';
import 'camera_api.g.dart';
import 'probe_metrics.dart';

/// Platform boundary for the C1 hardware probe.
abstract interface class ProbeGateway {
  /// Runs the native lens, intrinsics, and 4K60 encoder probe.
  Future<Result<String>> runNativeProbe();

  /// Reads Apple's CMClockGetHostTimeClock() in nanoseconds.
  Future<Result<int>> hostClockNs();

  /// Streams [frameCount] encoded frames of [frameBytes] bytes at 60 fps.
  Stream<ProbeFrame> streamProbeFrames(int frameCount, int frameBytes);

  /// Saves the merged JSON report to Documents and returns the file path.
  Future<Result<String>> saveProbeReport(String json);

  /// Opens the native share sheet for the file at [path].
  Future<Result<void>> shareProbeFile(String path);
}

/// Pigeon-backed implementation used on iOS.
final class PigeonProbeGateway implements ProbeGateway {
  /// Creates a gateway over [api].
  PigeonProbeGateway({ProbeHostApi? api}) : _api = api ?? ProbeHostApi();

  final ProbeHostApi _api;

  @override
  Future<Result<String>> runNativeProbe() => _guard(
    id: 'probe.native',
    fix: 'Grant camera permission and run again.',
    call: _api.runProbe,
  );

  @override
  Future<Result<int>> hostClockNs() => _guard(
    id: 'probe.clock',
    fix: 'Check the Pigeon channel registration on iOS.',
    call: _api.hostClockNs,
  );

  @override
  Stream<ProbeFrame> streamProbeFrames(int frameCount, int frameBytes) =>
      _api.streamProbeFrames(frameCount, frameBytes);

  @override
  Future<Result<String>> saveProbeReport(String json) => _guard(
    id: 'probe.save',
    fix: 'Check Documents directory write permissions.',
    call: () => _api.saveProbeReport(json),
  );

  @override
  Future<Result<void>> shareProbeFile(String path) => _guard(
    id: 'probe.share',
    fix: 'Copy the JSON text directly from the screen.',
    call: () => _api.shareProbeFile(path),
  );

  Future<Result<T>> _guard<T>({
    required String id,
    required String fix,
    required Future<T> Function() call,
  }) async {
    try {
      return Ok<T>(await call());
    } on PlatformException catch (e) {
      return Err<T>(id: id, message: e.message ?? e.code, fix: fix);
    } on Exception catch (e) {
      return Err<T>(id: id, message: e.toString(), fix: fix);
    }
  }
}

/// Fake gateway for Windows desktop preview and local tests.
final class FakeProbeGateway implements ProbeGateway {
  /// Creates a fake gateway with an optional [clockOffsetUs].
  FakeProbeGateway({this.clockOffsetUs = 50000});

  /// Synthetic offset between host clock and Dart monotonic clock.
  final int clockOffsetUs;
  final Stopwatch _watch = Stopwatch()..start();

  @override
  Future<Result<String>> runNativeProbe() async {
    final fake = <String, Object?>{
      'platform': 'fake-desktop',
      'lenses': <Object?>[],
      'encoder4k60': <String, Object?>{
        'framesIn': 600,
        'framesOut': 600,
        'dropped': 0,
        'meanEncodeMs': 4.2,
      },
    };
    return Ok<String>(jsonEncode(fake));
  }

  @override
  Future<Result<int>> hostClockNs() async =>
      Ok<int>((_watch.elapsedMicroseconds + clockOffsetUs) * 1000);

  @override
  Stream<ProbeFrame> streamProbeFrames(int frameCount, int frameBytes) async* {
    final payload = Uint8List(frameBytes);
    for (var i = 0; i < frameCount; i++) {
      yield ProbeFrame(
        seq: i,
        timestampNs: _watch.elapsedMicroseconds * 1000,
        payload: payload,
      );
    }
  }

  @override
  Future<Result<String>> saveProbeReport(String json) async =>
      const Ok<String>('Documents/probe-fake.json');

  @override
  Future<Result<void>> shareProbeFile(String path) async =>
      const Ok<void>(null);
}

/// Completed probe payload and where it was saved on disk.
final class ProbeOutput {
  /// Creates a probe output.
  const ProbeOutput({required this.json, required this.savedPath});

  /// Pretty-printed JSON report.
  final String json;

  /// Saved file path in Documents, or empty if saving failed.
  final String savedPath;
}

/// Runs all C1 hardware, channel, and clock measurements and writes one JSON.
final class ProbeRepository {
  /// Creates a probe repository with configurable test parameters.
  ProbeRepository({
    required this._gateway,
    this.channelFrameCount = 300,
    this.channelFrameBytes = 166667,
    this.clockBurstCount = 100,
    this.clockDriftDelay = const Duration(seconds: 60),
  });

  final ProbeGateway _gateway;

  /// Number of frames streamed over the Pigeon channel at 60 fps.
  final int channelFrameCount;

  /// Size of each streamed frame in bytes (~80 Mbit/s at 60 fps).
  final int channelFrameBytes;

  /// Paired clock reads per burst.
  final int clockBurstCount;

  /// Wait between the two clock bursts.
  final Duration clockDriftDelay;

  /// Runs every probe step in order, recording any step failure in the JSON.
  Future<ProbeOutput> runAll({void Function(String stage)? onStage}) async {
    onStage?.call('Running native lens, intrinsics, and 4K60 encoder probe...');
    final nativeResult = await _gateway.runNativeProbe();
    final (nativeJson, nativeError) = switch (nativeResult) {
      Ok(:final value) => (value, null),
      Err(:final id, :final message) => (null, '$id: $message'),
    };

    onStage?.call('Measuring 60 fps Pigeon channel throughput in isolate...');
    final channelJson = await _measureChannel();

    onStage?.call(
      'Measuring Dart vs CMClockGetHostTimeClock '
      '(${clockDriftDelay.inSeconds} s drift)...',
    );
    final clockJson = await _measureClock();

    final merged = mergeProbeReport(
      nativeJson: nativeJson,
      nativeError: nativeError,
      channel: channelJson,
      clock: clockJson,
    );

    onStage?.call('Saving report to Documents...');
    final saveResult = await _gateway.saveProbeReport(merged);
    final savedPath = switch (saveResult) {
      Ok(:final value) => value,
      Err() => '',
    };
    return ProbeOutput(json: merged, savedPath: savedPath);
  }

  /// Presents the native share sheet for [path].
  Future<Result<void>> share(String path) => _gateway.shareProbeFile(path);

  Future<Map<String, Object?>> _measureChannel() async {
    final replyPort = ReceivePort();
    final readyPort = ReceivePort();
    Isolate? worker;
    try {
      worker = await Isolate.spawn<List<Object?>>(_channelWorker, <Object?>[
        readyPort.sendPort,
        replyPort.sendPort,
      ]);
      final workerSend = await readyPort.first as SendPort;
      final watch = Stopwatch()..start();
      await for (final frame in _gateway.streamProbeFrames(
        channelFrameCount,
        channelFrameBytes,
      )) {
        final data = TransferableTypedData.fromList(<Uint8List>[frame.payload]);
        workerSend.send(<Object?>[frame.seq, data]);
      }
      watch.stop();
      workerSend.send(null);
      final summary = await replyPort.first as List<Object?>;
      return buildChannelReport(
        framesExpected: channelFrameCount,
        framesReceived: summary[0]! as int,
        sequenceGaps: summary[1]! as int,
        totalBytes: summary[2]! as int,
        elapsedSeconds: watch.elapsedMicroseconds / 1e6,
      );
    } on Exception catch (e) {
      return <String, Object?>{'error': e.toString()};
    } finally {
      replyPort.close();
      readyPort.close();
      worker?.kill(priority: Isolate.immediate);
    }
  }

  Future<Map<String, Object?>> _measureClock() async {
    final watch = Stopwatch()..start();
    final burst1 = await _readClockBurst(watch);
    if (burst1 case Err(:final id, :final message)) {
      return <String, Object?>{'error': '$id: $message'};
    }
    final tStartUs = watch.elapsedMicroseconds;
    await Future<void>.delayed(clockDriftDelay);
    final elapsedSeconds = (watch.elapsedMicroseconds - tStartUs) / 1e6;
    final burst2 = await _readClockBurst(watch);
    if (burst2 case Err(:final id, :final message)) {
      return <String, Object?>{'error': '$id: $message'};
    }
    return buildClockReport(
      burst1: (burst1 as Ok<List<ClockSample>>).value,
      burst2: (burst2 as Ok<List<ClockSample>>).value,
      elapsedSeconds: elapsedSeconds,
    );
  }

  Future<Result<List<ClockSample>>> _readClockBurst(Stopwatch watch) async {
    final samples = <ClockSample>[];
    for (var i = 0; i < clockBurstCount; i++) {
      final beforeUs = watch.elapsedMicroseconds;
      final hostResult = await _gateway.hostClockNs();
      final afterUs = watch.elapsedMicroseconds;
      switch (hostResult) {
        case Err(:final id, :final message, :final fix):
          return Err<List<ClockSample>>(id: id, message: message, fix: fix);
        case Ok(:final value):
          final midUs = (beforeUs + afterUs) ~/ 2;
          samples.add((
            dartUs: midUs,
            hostNs: value,
            rttUs: afterUs - beforeUs,
          ));
      }
    }
    return Ok<List<ClockSample>>(samples);
  }
}

void _channelWorker(List<Object?> ports) {
  final readySend = ports[0]! as SendPort;
  final replySend = ports[1]! as SendPort;
  final inbox = ReceivePort();
  readySend.send(inbox.sendPort);

  var framesReceived = 0;
  var sequenceGaps = 0;
  var totalBytes = 0;
  int? lastSeq;

  inbox.listen((Object? message) {
    if (message == null) {
      replySend.send(<Object?>[framesReceived, sequenceGaps, totalBytes]);
      inbox.close();
      return;
    }
    final item = message as List<Object?>;
    final seq = item[0]! as int;
    final transferable = item[1]! as TransferableTypedData;
    final bytes = transferable.materialize().asUint8List();
    if (lastSeq != null && seq != lastSeq! + 1) {
      sequenceGaps++;
    }
    lastSeq = seq;
    framesReceived++;
    totalBytes += bytes.length;
  });
}

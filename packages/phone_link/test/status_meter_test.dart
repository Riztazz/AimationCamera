import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

final class _FakeClock implements Clock {
  int now;
  _FakeClock(this.now);
  @override
  int nowNs() => now;
}

FrameHeader _videoHeader({
  required FrameKind kind,
  required int seq,
  required int frameIndex,
}) => FrameHeader(
  kind: kind,
  flags: FrameFlag.recorded,
  seq: seq,
  frameIndex: frameIndex,
  captureTimeNs: frameIndex * 16_666_667,
  exposureNs: 4000000,
  iso: 320.0,
  lensPosition: 0.5,
  fx: 1000.0,
  fy: 1000.0,
  cx: 960.0,
  cy: 540.0,
  zoom: 1.0,
  widthPx: 1920,
  heightPx: 1080,
  gravity: (0.0, -1.0, 0.0),
  rotationRateRadPerS: (0.0, 0.0, 0.0),
  payloadBytes: 0,
);

void main() {
  test('StatusMeter measures socket Mbit/s, counts dropped frames from frameIndex gaps, and fills StatusMessage', () {
    final clock = _FakeClock(1_000_000_000);
    final meter = StatusMeter(clock);

    meter.onMediaFrame(
      _videoHeader(kind: FrameKind.parameterSets, seq: 1, frameIndex: 0),
    );
    meter.onMediaFrame(
      _videoHeader(kind: FrameKind.key, seq: 2, frameIndex: 0),
    );
    meter.onMediaFrame(
      _videoHeader(kind: FrameKind.delta, seq: 3, frameIndex: 1),
    );
    meter.onMediaFrame(
      _videoHeader(kind: FrameKind.delta, seq: 4, frameIndex: 4),
    );
    meter.onMediaFrame(
      _videoHeader(kind: FrameKind.endOfTake, seq: 5, frameIndex: 10),
    );

    expect(
      meter.dropped,
      2,
      reason: 'gap from frameIndex 1 to 4 is 2 dropped frames; kind 0 and kind 3 are ignored',
    );

    meter.onSocketBytes(10_000_000);
    clock.now += 1_000_000_000;

    const inputs = StatusInputs(
      fps: 59.9,
      thermal: ThermalState.fair,
      battery: 0.75,
      charging: false,
      freeStorageMb: 42000,
      expiresDays: 6,
    );
    final status = meter.build(inputs, spoolS: 2.5);

    expect(status.fps, 59.9);
    expect(
      status.mbps,
      closeTo(80.0, 1e-6),
      reason: '10 MB in 1 s equals 80 Mbit/s',
    );
    expect(status.spoolS, 2.5);
    expect(status.dropped, 2);
    expect(status.thermal, ThermalState.fair);
    expect(status.battery, 0.75);
    expect(status.charging, isFalse);
    expect(status.freeStorageMb, 42000);
    expect(status.expiresDays, 6);

    clock.now += 1_000_000_000;
    expect(
      meter.sampleMbps(),
      0.0,
      reason: 'window resets after sampling when no new bytes arrive',
    );
  });
}

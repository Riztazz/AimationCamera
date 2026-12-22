import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_control_map.dart';
import 'package:aimation_camera/data/offline_capture_policy.dart';
import 'package:aimation_camera/data/offline_depth_policy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;

void main() {
  test('ConfigureMessage, WelcomeMessage, and withSettingsReplyTo preserve depth and depthFps', () {
    final cfgEvent =
        mapControlMessage(
              const pl.ConfigureMessage(
                cmdId: 5,
                lens: 'back-wide',
                widthPx: 1920,
                heightPx: 1080,
                fps: 30,
                mbps: 16,
                keyIntervalS: 1,
                depth: true,
                depthFps: 30,
              ),
              pcName: 'PC',
            )!
            as LinkConfigure;
    expect(cfgEvent.config.depth, isTrue);
    expect(cfgEvent.config.depthFps, 30);

    final welcome =
        mapControlMessage(
              const pl.WelcomeMessage(
                protocol: 3,
                shared: '84e923e',
                ackSeq: 1,
                take: 't-depth',
                configure: pl.ConfigureParams(
                  lens: 'back-wide',
                  widthPx: 3840,
                  heightPx: 2160,
                  fps: 30,
                  mbps: 50,
                  keyIntervalS: 1,
                  depth: true,
                  depthFps: 15,
                ),
              ),
              pcName: 'PC',
            )!
            as LinkWelcome;
    expect(welcome.configure?.depth, isTrue);
    expect(welcome.configure?.depthFps, 15);

    const settings = pl.SettingsMessage(
      lens: 'back-wide',
      widthPx: 1920,
      heightPx: 1080,
      fps: 30,
      mbps: 16,
      keyIntervalS: 1,
      zoom: 1.0,
      focus: pl.FocusControl(mode: pl.FocusMode.auto),
      shutter: pl.ShutterControl(mode: pl.ShutterMode.auto, nowS: 0.004),
      iso: pl.IsoControl(mode: pl.IsoMode.auto, now: 100),
      whiteBalance: pl.WhiteBalanceMode.auto,
      stabilization: 'off',
      torch: false,
      depth: true,
      depthFps: 30,
      refused: <pl.RefusedSetting>[],
    );
    final correlated = withSettingsReplyTo(settings, 9);
    expect(correlated.replyTo, 9);
    expect(correlated.depth, isTrue);
    expect(correlated.depthFps, 30);
  });

  test('resolveOfflineModeForDepth switches 1080p60 to 1080p30 and remembers fallbackFrom', () {
    const lens = pl.Lens(
      id: 'back-wide',
      label: 'Wide 1x',
      position: 'back',
      focal35Mm: 26,
      modes: <pl.VideoMode>[
        pl.VideoMode(widthPx: 1920, heightPx: 1080, fps: <int>[30, 60]),
        pl.VideoMode(widthPx: 3840, heightPx: 2160, fps: <int>[30]),
      ],
      focusModes: <String>['auto'],
      whiteBalanceModes: <String>['auto'],
      stabilizationOff: true,
      intrinsics: 'per-frame',
      distortion: false,
      torch: true,
      depth: pl.LensDepthCapability(
        kind: 'lidar',
        modes: <pl.DepthMode>[
          pl.DepthMode(
            widthPx: 1920,
            heightPx: 1080,
            fps: <int>[30],
            depthWidthPx: 320,
            depthHeightPx: 180,
            maxDepthFps: 30,
          ),
        ],
      ),
    );
    final modes = buildOfflineModes(lens);
    final mode60 = modes.firstWhere((m) => m.height == 1080 && m.fps == 60);
    final resolved = resolveOfflineModeForDepth(
      lens: lens,
      modes: modes,
      current: mode60,
    );
    expect(resolved, isNotNull);
    expect(resolved!.mode.label, '1080p30');
    expect(resolved.fallbackFrom, mode60);
    expect(resolved.depthMode.maxDepthFps, 30);
  });

  test('FakeCameraBackend emits valid AIMD zlib depth frames at idle/record rates and refuses invalid depth modes', () async {
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 5),
    );
    addTearDown(camera.dispose);

    final scan = (await camera.scan() as pl.Ok<CapabilityReport>).value;
    expect(scan.hasDepth, isTrue);
    expect(scan.notUsedYetLabels, isNot(contains('LiDAR depth')));

    final badLens = (await camera.configure(
      CameraConfig(
        lens: 'back-tele',
        width: 1920,
        height: 1080,
        fps: 30,
        mbps: 16,
        keyIntervalS: 1,
        depth: true,
        depthFps: 30,
      ),
    ) as pl.Ok<pl.SettingsMessage>).value;
    expect(badLens.refused.single.field, 'depth');
    expect(badLens.depth, isFalse);

    final badFps = (await camera.configure(
      CameraConfig(
        lens: 'back-wide',
        width: 1920,
        height: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
        depth: true,
        depthFps: 30,
      ),
    ) as pl.Ok<pl.SettingsMessage>).value;
    expect(badFps.refused.single.field, 'depth');

    final okCfg = (await camera.configure(
      CameraConfig(
        lens: 'back-wide',
        width: 1920,
        height: 1080,
        fps: 30,
        mbps: 16,
        keyIntervalS: 1,
        depth: true,
        depthFps: 30,
      ),
    ) as pl.Ok<pl.SettingsMessage>).value;
    expect(okCfg.depth, isTrue);
    expect(okCfg.depthFps, 30);

    final received = <EncodedFrame>[];
    final sub = camera.frames.listen((res) {
      if (res case pl.Ok(:final value)) received.add(value);
    });
    addTearDown(sub.cancel);

    await camera.start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final idleDepth = received
        .where((f) => f.kind == pl.FrameKind.depth.wire)
        .toList();
    final idleRgb = received
        .where((f) => f.kind != pl.FrameKind.depth.wire)
        .toList();
    expect(idleDepth, isNotEmpty);
    expect(
      idleDepth.length,
      lessThanOrEqualTo((idleRgb.length + 1) ~/ 2 + 1),
      reason: 'idle preview depth runs at half RGB rate (~15 Hz)',
    );
    expect(idleDepth.first.flags & pl.FrameFlag.recorded, 0);
    expect(idleDepth.first.width, 320);
    expect(idleDepth.first.height, 180);

    final decoded = pl.AimdCodec.decode(idleDepth.first.bytes);
    expect(decoded, isA<pl.Ok<pl.AimdFrame>>());
    final aimd = (decoded as pl.Ok<pl.AimdFrame>).value;
    expect(aimd.header.format, pl.AimdFormat.uint16Mm);
    expect(aimd.header.compression, pl.AimdCompression.zlib);
    expect(aimd.header.depthFlags, pl.AimdDepthFlag.alignedToRgb);
    expect(aimd.header.sourceKind, pl.AimdSourceKind.lidar);
    expect(aimd.header.widthPx, 320);
    expect(aimd.header.heightPx, 180);
    expect(aimd.decodeDepthMmGrid().first, 1500);

    received.clear();
    await camera.startRecording(autoLock: true);
    await Future<void>.delayed(const Duration(milliseconds: 45));
    await camera.stop();
    final recDepth = received
        .where((f) => f.kind == pl.FrameKind.depth.wire)
        .toList();
    expect(recDepth, isNotEmpty);
    expect(recDepth.first.flags & pl.FrameFlag.recorded, isNonZero);
  });
}

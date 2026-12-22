import 'dart:typed_data';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok;

import 'camera_api.g.dart';
import 'camera_models.dart';

/// Builds the synthetic `hello` JSON payload returned by `FakeCameraBackend.scan`.
Map<String, Object?> buildFakeHelloJson({
  int? expiresDays,
  List<Object?>? customLenses,
}) => <String, Object?>{
  'type': 'hello',
  'app': appVersion,
  'protocol': protocolVersion,
  'shared': sharedPin,
  'phoneId': '6f1c2a4e-8b3d-4f6a-9c2e-1d7b5a3e9f10',
  'device': <String, Object?>{
    'platform': 'ios',
    'model': 'Fake-iPhone14,2',
    'os': '26.1',
    'name': 'Fake iPhone',
  },
  'clock': 'sensor',
  'expires_days': expiresDays,
  'lenses':
      customLenses ??
      <Object?>[
        <String, Object?>{
          'id': 'back-wide',
          'label': 'Wide 1x',
          'position': 'back',
          'sensorOrientation_deg': 90,
          'focal35_mm': 26,
          'modes': <Object?>[
            <String, Object?>{
              'w': 1920,
              'h': 1080,
              'fps': <int>[30, 60, 120],
            },
            <String, Object?>{
              'w': 3840,
              'h': 2160,
              'fps': <int>[30],
            },
          ],
          'shutter_ns': <int>[20000, 333333333],
          'iso': <int>[32, 3072],
          'focus': <String>['auto', 'locked', 'position'],
          'whiteBalance': <String>['auto', 'locked'],
          'stabilizationOff': true,
          'intrinsics': 'per-frame',
          'distortion': false,
          'torch': true,
          'depth': <String, Object?>{
            'kind': 'lidar',
            'modes': <Object?>[
              <String, Object?>{
                'w': 1920,
                'h': 1080,
                'fps': <int>[30],
                'depthW': 320,
                'depthH': 180,
                'maxDepthFps': 30,
              },
              <String, Object?>{
                'w': 3840,
                'h': 2160,
                'fps': <int>[30],
                'depthW': 320,
                'depthH': 180,
                'maxDepthFps': 30,
              },
            ],
          },
        },
      ],
  'encoders': <Object?>[
    <String, Object?>{
      'codec': 'h264',
      'profile': 'high',
      'max': <String, Object?>{'w': 3840, 'h': 2160, 'fps': 30, 'mbps': 120},
    },
  ],
  'notUsedYet': <String, Object?>{
    'encoders': <Object?>[
      <String, Object?>{'codec': 'hevc', 'profile': 'main'},
    ],
    'multiCamera': <Object?>[
      <String>['back-wide', 'back-tele'],
    ],
  },
  'imu': <String, Object?>{'gravity': true, 'gyro_hz': 100},
  'status': <String>['thermal', 'battery', 'storage'],
};

/// Encodes one synthetic RFC 1950 zlib-compressed Protocol v3 `AIMD` payload.
Uint8List buildFakeAimdPayload({int width = 320, int height = 180}) {
  final raw = Uint8List(width * height * 2);
  final view = ByteData.sublistView(raw);
  for (var y = 0; y < height; y++) {
    final mm = 1500 + (y * 1000 ~/ height);
    for (var x = 0; x < width; x++) {
      view.setUint16((y * width + x) * 2, mm, Endian.little);
    }
  }
  final header = pl.AimdHeader(
    format: pl.AimdFormat.uint16Mm,
    compression: pl.AimdCompression.zlib,
    depthFlags: pl.AimdDepthFlag.alignedToRgb,
    sourceKind: pl.AimdSourceKind.lidar,
    widthPx: width,
    heightPx: height,
    uncompressedBytes: raw.length,
  );
  return (pl.AimdCodec.encode(
    header,
    raw,
    zlibLevel: 1,
  ) as Ok<Uint8List>).value;
}

/// Builds a synthetic `FrameKind.depth` [EncodedFrame] aligned to RGB [config].
EncodedFrame buildFakeDepthFrame({
  required CameraConfig config,
  required int frameIndex,
  required int captureTimeNs,
  required bool isRecording,
  required Uint8List aimdPayload,
  int depthWidth = 320,
  int depthHeight = 180,
}) {
  final sx = config.width > 0 ? depthWidth / config.width : 1.0;
  final sy = config.height > 0 ? depthHeight / config.height : 1.0;
  return EncodedFrame(
    stream: 0,
    kind: pl.FrameKind.depth.wire,
    flags: (isRecording ? pl.FrameFlag.recorded : 0) | 0x3E,
    frameIndex: frameIndex,
    captureTimeNs: captureTimeNs,
    exposureNs: 0,
    iso: 0.0,
    lensPosition: 0.0,
    fx: 2871.3 * sx,
    fy: 2871.3 * sy,
    cx: 1921.4 * sx,
    cy: 1079.2 * sy,
    zoom: 1.0,
    width: depthWidth,
    height: depthHeight,
    gravityX: 0.01,
    gravityY: -0.99,
    gravityZ: 0.05,
    rotationRateX: 0.001,
    rotationRateY: 0.0,
    rotationRateZ: -0.002,
    bytes: aimdPayload,
  );
}

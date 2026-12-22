import 'messages.dart';

/// Encodes [msg] to a canonical key-ordered JSON map.
Map<String, Object?> helloToJsonMap(HelloMessage msg) => <String, Object?>{
  'type': 'hello',
  'app': msg.app,
  'protocol': msg.protocol,
  'shared': msg.shared,
  'phoneId': msg.phoneId,
  'device': <String, Object?>{
    'platform': msg.device.platform,
    'model': msg.device.model,
    'os': msg.device.os,
    'name': msg.device.name,
  },
  'clock': msg.clock.wire,
  'expires_days': msg.expiresDays,
  'lenses': msg.lenses
      .map(
        (l) => <String, Object?>{
          'id': l.id,
          'label': l.label,
          'position': l.position,
          'sensorOrientation_deg': l.sensorOrientationDeg,
          'focal35_mm': l.focal35Mm,
          'modes': l.modes
              .map(
                (m) => <String, Object?>{
                  'w': m.widthPx,
                  'h': m.heightPx,
                  'fps': m.fps,
                },
              )
              .toList(),
          if (l.shutterNs != null)
            'shutter_ns': <int>[l.shutterNs!.$1, l.shutterNs!.$2],
          if (l.iso != null) 'iso': <int>[l.iso!.$1, l.iso!.$2],
          'focus': l.focusModes,
          'whiteBalance': l.whiteBalanceModes,
          'stabilizationOff': l.stabilizationOff,
          'intrinsics': l.intrinsics,
          'distortion': l.distortion,
          'torch': l.torch,
          if (l.depth != null)
            'depth': <String, Object?>{
              'kind': l.depth!.kind,
              'modes': l.depth!.modes
                  .map(
                    (dm) => <String, Object?>{
                      'w': dm.widthPx,
                      'h': dm.heightPx,
                      'fps': dm.fps,
                      'depthW': dm.depthWidthPx,
                      'depthH': dm.depthHeightPx,
                      'maxDepthFps': dm.maxDepthFps,
                    },
                  )
                  .toList(),
            },
        },
      )
      .toList(),
  'encoders': msg.encoders
      .map(
        (e) => <String, Object?>{
          'codec': e.codec,
          'profile': e.profile,
          'max': <String, Object?>{
            'w': e.max.widthPx,
            'h': e.max.heightPx,
            'fps': e.max.fps,
            'mbps': e.max.mbps,
          },
        },
      )
      .toList(),
  if (msg.notUsedYet != null)
    'notUsedYet': <String, Object?>{
      if (msg.notUsedYet!.encoders != null)
        'encoders': msg.notUsedYet!.encoders!
            .map(
              (e) => <String, Object?>{'codec': e.codec, 'profile': e.profile},
            )
            .toList(),
      if (msg.notUsedYet!.depth != null)
        'depth': <String, Object?>{
          'kind': msg.notUsedYet!.depth!.kind,
          'w': msg.notUsedYet!.depth!.widthPx,
          'h': msg.notUsedYet!.depth!.heightPx,
          'fps': msg.notUsedYet!.depth!.fps,
        },
      if (msg.notUsedYet!.multiCamera != null)
        'multiCamera': msg.notUsedYet!.multiCamera,
      if (msg.notUsedYet!.lensPose != null)
        'lensPose': msg.notUsedYet!.lensPose,
      if (msg.notUsedYet!.hdr10 != null) 'hdr10': msg.notUsedYet!.hdr10,
    },
  'imu': <String, Object?>{
    'gravity': msg.imu.gravity,
    'gyro_hz': msg.imu.gyroHz,
  },
  'status': msg.status,
};

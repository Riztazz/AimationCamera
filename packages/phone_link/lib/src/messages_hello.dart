import 'capabilities.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'result.dart';

/// Parses a `hello` JSON object into [HelloMessage].
Result<ControlMessage> parseHelloMessage(Map<String, Object?> obj) {
  final app = requireString(obj, 'app');
  if (app case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final protocol = requireInt32(obj, 'protocol');
  if (protocol case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final shared = requireString(obj, 'shared');
  if (shared case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final phoneId = requireString(obj, 'phoneId');
  if (phoneId case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final devRes = requireObject(obj, 'device');
  if (devRes case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final devObj = (devRes as Ok<Map<String, Object?>>).value;
  final platform = requireString(devObj, 'platform', 'device');
  if (platform case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final model = requireString(devObj, 'model', 'device');
  if (model case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final os = requireString(devObj, 'os', 'device');
  if (os case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final name = requireString(devObj, 'name', 'device');
  if (name case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final clock = requireEnum(
    obj,
    'clock',
    ClockKind.fromWire,
    "'sensor' or 'unknown'",
  );
  if (clock case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final expires = requireNullableInt32(obj, 'expires_days');
  if (expires case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final rawLenses = obj['lenses'];
  if (rawLenses is! List<Object?>) {
    return badField('lenses', 'an array');
  }
  final lenses = <Lens>[];
  for (var i = 0; i < rawLenses.length; i++) {
    final lensRes = _parseLens(rawLenses[i], 'lenses[$i]');
    if (lensRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    lenses.add((lensRes as Ok<Lens>).value);
  }

  final rawEncoders = obj['encoders'];
  if (rawEncoders is! List<Object?>) {
    return badField('encoders', 'an array');
  }
  final encoders = <EncoderCapability>[];
  for (var i = 0; i < rawEncoders.length; i++) {
    final encRes = _parseEncoder(rawEncoders[i], 'encoders[$i]');
    if (encRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    encoders.add((encRes as Ok<EncoderCapability>).value);
  }

  NotUsedYet? unused;
  if (obj.containsKey('notUsedYet')) {
    final uRes = _parseNotUsedYet(obj['notUsedYet'], 'notUsedYet');
    if (uRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    unused = (uRes as Ok<NotUsedYet>).value;
  }

  final imuRes = requireObject(obj, 'imu');
  if (imuRes case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final imuObj = (imuRes as Ok<Map<String, Object?>>).value;
  final gravity = requireBool(imuObj, 'gravity', 'imu');
  if (gravity case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final gyroHz = requireInt32(imuObj, 'gyro_hz', 'imu');
  if (gyroHz case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final status = requireStringList(obj, 'status');
  if (status case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  return Ok(
    HelloMessage(
      app: (app as Ok<String>).value,
      protocol: (protocol as Ok<int>).value,
      shared: (shared as Ok<String>).value,
      phoneId: (phoneId as Ok<String>).value,
      device: DeviceInfo(
        platform: (platform as Ok<String>).value,
        model: (model as Ok<String>).value,
        os: (os as Ok<String>).value,
        name: (name as Ok<String>).value,
      ),
      clock: (clock as Ok<ClockKind>).value,
      expiresDays: (expires as Ok<int?>).value,
      lenses: lenses,
      encoders: encoders,
      notUsedYet: unused,
      imu: ImuCapability(
        gravity: (gravity as Ok<bool>).value,
        gyroHz: (gyroHz as Ok<int>).value,
      ),
      status: (status as Ok<List<String>>).value,
    ),
  );
}

Result<Lens> _parseLens(Object? raw, String path) {
  if (raw is! Map<String, Object?>) {
    return badField(path, 'an object');
  }
  final id = requireString(raw, 'id', path);
  if (id case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final label = requireString(raw, 'label', path);
  if (label case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final position = requireString(raw, 'position', path);
  if (position case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final focal = requireInt32(raw, 'focal35_mm', path);
  if (focal case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final modesPath = joinPath(path, 'modes');
  final rawModes = raw['modes'];
  if (rawModes is! List<Object?>) {
    return badField(modesPath, 'an array of mode objects');
  }
  final modes = <VideoMode>[];
  for (var i = 0; i < rawModes.length; i++) {
    final modePath = '$modesPath[$i]';
    final entry = rawModes[i];
    if (entry is! Map<String, Object?>) {
      return badField(modePath, 'an object');
    }
    final w = requireInt32(entry, 'w', modePath);
    if (w case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final h = requireInt32(entry, 'h', modePath);
    if (h case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final fps = requireInt32List(entry, 'fps', modePath);
    if (fps case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    modes.add(
      VideoMode(
        widthPx: (w as Ok<int>).value,
        heightPx: (h as Ok<int>).value,
        fps: (fps as Ok<List<int>>).value,
      ),
    );
  }

  (int, int)? shutter;
  if (raw.containsKey('shutter_ns')) {
    final sPath = joinPath(path, 'shutter_ns');
    final arr = raw['shutter_ns'];
    if (arr is! List<Object?> || arr.length != 2) {
      return badField(sPath, 'a 2-element integer array');
    }
    final lo = asInt64(arr[0], sPath);
    if (lo case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final hi = asInt64(arr[1], sPath);
    if (hi case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    shutter = ((lo as Ok<int>).value, (hi as Ok<int>).value);
  }

  (int, int)? iso;
  if (raw.containsKey('iso')) {
    final iPath = joinPath(path, 'iso');
    final arr = raw['iso'];
    if (arr is! List<Object?> || arr.length != 2) {
      return badField(iPath, 'a 2-element integer array');
    }
    final lo = asInt32(arr[0], iPath);
    if (lo case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final hi = asInt32(arr[1], iPath);
    if (hi case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    iso = ((lo as Ok<int>).value, (hi as Ok<int>).value);
  }

  final focus = requireStringList(raw, 'focus', path);
  if (focus case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final wb = requireStringList(raw, 'whiteBalance', path);
  if (wb case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final stab = requireBool(raw, 'stabilizationOff', path);
  if (stab case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final intrinsics = requireString(raw, 'intrinsics', path);
  if (intrinsics case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final distortion = requireBool(raw, 'distortion', path);
  if (distortion case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final torch = requireBool(raw, 'torch', path);
  if (torch case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  return Ok(
    Lens(
      id: (id as Ok<String>).value,
      label: (label as Ok<String>).value,
      position: (position as Ok<String>).value,
      focal35Mm: (focal as Ok<int>).value,
      modes: modes,
      shutterNs: shutter,
      iso: iso,
      focusModes: (focus as Ok<List<String>>).value,
      whiteBalanceModes: (wb as Ok<List<String>>).value,
      stabilizationOff: (stab as Ok<bool>).value,
      intrinsics: (intrinsics as Ok<String>).value,
      distortion: (distortion as Ok<bool>).value,
      torch: (torch as Ok<bool>).value,
    ),
  );
}

Result<EncoderCapability> _parseEncoder(Object? raw, String path) {
  if (raw is! Map<String, Object?>) {
    return badField(path, 'an object');
  }
  final codec = requireString(raw, 'codec', path);
  if (codec case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final profile = requireString(raw, 'profile', path);
  if (profile case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final maxPath = joinPath(path, 'max');
  final maxObj = raw['max'];
  if (maxObj is! Map<String, Object?>) {
    return badField(maxPath, 'an object');
  }
  final w = requireInt32(maxObj, 'w', maxPath);
  if (w case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final h = requireInt32(maxObj, 'h', maxPath);
  if (h case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final fps = requireInt32(maxObj, 'fps', maxPath);
  if (fps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final mbps = requireInt32(maxObj, 'mbps', maxPath);
  if (mbps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    EncoderCapability(
      codec: (codec as Ok<String>).value,
      profile: (profile as Ok<String>).value,
      max: EncoderMax(
        widthPx: (w as Ok<int>).value,
        heightPx: (h as Ok<int>).value,
        fps: (fps as Ok<int>).value,
        mbps: (mbps as Ok<int>).value,
      ),
    ),
  );
}

Result<NotUsedYet> _parseNotUsedYet(Object? raw, String path) {
  if (raw is! Map<String, Object?>) {
    return badField(path, 'an object');
  }
  List<UnusedEncoder>? encoders;
  if (raw.containsKey('encoders')) {
    final encPath = joinPath(path, 'encoders');
    final arr = raw['encoders'];
    if (arr is! List<Object?>) {
      return badField(encPath, 'an array');
    }
    encoders = <UnusedEncoder>[];
    for (var i = 0; i < arr.length; i++) {
      final itemPath = '$encPath[$i]';
      final item = arr[i];
      if (item is! Map<String, Object?>) {
        return badField(itemPath, 'an object');
      }
      final codec = requireString(item, 'codec', itemPath);
      if (codec case Err(:final id, :final message, :final fix)) {
        return Err(id: id, message: message, fix: fix);
      }
      final profile = requireString(item, 'profile', itemPath);
      if (profile case Err(:final id, :final message, :final fix)) {
        return Err(id: id, message: message, fix: fix);
      }
      encoders.add(
        UnusedEncoder(
          codec: (codec as Ok<String>).value,
          profile: (profile as Ok<String>).value,
        ),
      );
    }
  }
  DepthCapability? depth;
  if (raw.containsKey('depth')) {
    final dPath = joinPath(path, 'depth');
    final dObj = raw['depth'];
    if (dObj is! Map<String, Object?>) {
      return badField(dPath, 'an object');
    }
    final kind = requireString(dObj, 'kind', dPath);
    if (kind case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final w = requireInt32(dObj, 'w', dPath);
    if (w case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final h = requireInt32(dObj, 'h', dPath);
    if (h case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final fps = requireInt32(dObj, 'fps', dPath);
    if (fps case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    depth = DepthCapability(
      kind: (kind as Ok<String>).value,
      widthPx: (w as Ok<int>).value,
      heightPx: (h as Ok<int>).value,
      fps: (fps as Ok<int>).value,
    );
  }
  List<List<String>>? multiCamera;
  if (raw.containsKey('multiCamera')) {
    final mcPath = joinPath(path, 'multiCamera');
    final arr = raw['multiCamera'];
    if (arr is! List<Object?>) {
      return badField(mcPath, 'an array of string arrays');
    }
    multiCamera = <List<String>>[];
    for (final pair in arr) {
      if (pair is! List<Object?>) {
        return badField(mcPath, 'an array of string arrays');
      }
      final ids = <String>[];
      for (final id in pair) {
        if (id is! String) {
          return badField(mcPath, 'an array of string arrays');
        }
        ids.add(id);
      }
      multiCamera.add(ids);
    }
  }
  final lensPose = optionalBool(raw, 'lensPose', path);
  if (lensPose case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final hdr10 = optionalBool(raw, 'hdr10', path);
  if (hdr10 case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    NotUsedYet(
      encoders: encoders,
      depth: depth,
      multiCamera: multiCamera,
      lensPose: (lensPose as Ok<bool?>).value,
      hdr10: (hdr10 as Ok<bool?>).value,
    ),
  );
}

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

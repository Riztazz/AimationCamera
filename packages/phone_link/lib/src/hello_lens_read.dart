import 'capabilities.dart';
import 'json_collections.dart';
import 'json_fields.dart';
import 'result.dart';

/// Parses one `hello.lenses` entry at [path] into a [Lens].
Result<Lens> parseLens(Object? raw, String path) {
  if (raw is! Map<String, Object?>) return badField(path, 'an object');
  final id = requireString(raw, 'id', path);
  if (id case final Err<Object?> err) return err.retype();
  final label = requireString(raw, 'label', path);
  if (label case final Err<Object?> err) return err.retype();
  final position = requireString(raw, 'position', path);
  if (position case final Err<Object?> err) return err.retype();
  final sensorOrientation = requireSensorOrientation(
    raw,
    'sensorOrientation_deg',
    path,
  );
  if (sensorOrientation case final Err<Object?> err) return err.retype();
  final focal = requireInt32(raw, 'focal35_mm', path);
  if (focal case final Err<Object?> err) return err.retype();

  final modesPath = joinPath(path, 'modes');
  final rawModes = raw['modes'];
  if (rawModes is! List<Object?>) {
    return badField(modesPath, 'an array of mode objects');
  }
  final modes = <VideoMode>[];
  for (var i = 0; i < rawModes.length; i++) {
    final modePath = '$modesPath[$i]';
    final entry = rawModes[i];
    if (entry is! Map<String, Object?>) return badField(modePath, 'an object');
    final w = requireInt32(entry, 'w', modePath);
    if (w case final Err<Object?> err) return err.retype();
    final h = requireInt32(entry, 'h', modePath);
    if (h case final Err<Object?> err) return err.retype();
    final fps = requireInt32List(entry, 'fps', modePath);
    if (fps case final Err<Object?> err) return err.retype();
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
    if (lo case final Err<Object?> err) return err.retype();
    final hi = asInt64(arr[1], sPath);
    if (hi case final Err<Object?> err) return err.retype();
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
    if (lo case final Err<Object?> err) return err.retype();
    final hi = asInt32(arr[1], iPath);
    if (hi case final Err<Object?> err) return err.retype();
    iso = ((lo as Ok<int>).value, (hi as Ok<int>).value);
  }

  final focus = requireStringList(raw, 'focus', path);
  if (focus case final Err<Object?> err) return err.retype();
  final wb = requireStringList(raw, 'whiteBalance', path);
  if (wb case final Err<Object?> err) return err.retype();
  final stab = requireBool(raw, 'stabilizationOff', path);
  if (stab case final Err<Object?> err) return err.retype();
  final intrinsics = requireString(raw, 'intrinsics', path);
  if (intrinsics case final Err<Object?> err) return err.retype();
  final distortion = requireBool(raw, 'distortion', path);
  if (distortion case final Err<Object?> err) return err.retype();
  final torch = requireBool(raw, 'torch', path);
  if (torch case final Err<Object?> err) return err.retype();

  LensDepthCapability? depth;
  if (raw.containsKey('depth')) {
    final parsedDepth = _parseLensDepth(raw['depth'], joinPath(path, 'depth'));
    if (parsedDepth case final Err<Object?> err) return err.retype();
    depth = (parsedDepth as Ok<LensDepthCapability>).value;
  }

  return Ok(
    Lens(
      id: (id as Ok<String>).value,
      label: (label as Ok<String>).value,
      position: (position as Ok<String>).value,
      sensorOrientationDeg: (sensorOrientation as Ok<int>).value,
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
      depth: depth,
    ),
  );
}

Result<LensDepthCapability> _parseLensDepth(Object? raw, String path) {
  if (raw is! Map<String, Object?>) return badField(path, 'an object');
  final kind = requireString(raw, 'kind', path);
  if (kind case final Err<Object?> err) return err.retype();
  final modesPath = joinPath(path, 'modes');
  final rawModes = raw['modes'];
  if (rawModes is! List<Object?>) {
    return badField(modesPath, 'an array of depth mode objects');
  }
  final modes = <DepthMode>[];
  for (var i = 0; i < rawModes.length; i++) {
    final modePath = '$modesPath[$i]';
    final entry = rawModes[i];
    if (entry is! Map<String, Object?>) return badField(modePath, 'an object');
    final w = requireInt32(entry, 'w', modePath);
    if (w case final Err<Object?> err) return err.retype();
    final h = requireInt32(entry, 'h', modePath);
    if (h case final Err<Object?> err) return err.retype();
    final fps = requireInt32List(entry, 'fps', modePath);
    if (fps case final Err<Object?> err) return err.retype();
    final depthW = requireInt32(entry, 'depthW', modePath);
    if (depthW case final Err<Object?> err) return err.retype();
    final depthH = requireInt32(entry, 'depthH', modePath);
    if (depthH case final Err<Object?> err) return err.retype();
    final maxDepthFps = requireInt32(entry, 'maxDepthFps', modePath);
    if (maxDepthFps case final Err<Object?> err) return err.retype();
    modes.add(
      DepthMode(
        widthPx: (w as Ok<int>).value,
        heightPx: (h as Ok<int>).value,
        fps: (fps as Ok<List<int>>).value,
        depthWidthPx: (depthW as Ok<int>).value,
        depthHeightPx: (depthH as Ok<int>).value,
        maxDepthFps: (maxDepthFps as Ok<int>).value,
      ),
    );
  }
  return Ok(
    LensDepthCapability(kind: (kind as Ok<String>).value, modes: modes),
  );
}

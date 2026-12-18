import 'capabilities.dart';
import 'json_fields.dart';
import 'result.dart';

/// Parses one `hello.encoders` entry at [path] into an [EncoderCapability].
Result<EncoderCapability> parseEncoder(Object? raw, String path) {
  if (raw is! Map<String, Object?>) return badField(path, 'an object');
  final codec = requireString(raw, 'codec', path);
  if (codec case final Err<Object?> err) return err.retype();
  final profile = requireString(raw, 'profile', path);
  if (profile case final Err<Object?> err) return err.retype();
  final maxPath = joinPath(path, 'max');
  final maxObj = raw['max'];
  if (maxObj is! Map<String, Object?>) return badField(maxPath, 'an object');
  final w = requireInt32(maxObj, 'w', maxPath);
  if (w case final Err<Object?> err) return err.retype();
  final h = requireInt32(maxObj, 'h', maxPath);
  if (h case final Err<Object?> err) return err.retype();
  final fps = requireInt32(maxObj, 'fps', maxPath);
  if (fps case final Err<Object?> err) return err.retype();
  final mbps = requireInt32(maxObj, 'mbps', maxPath);
  if (mbps case final Err<Object?> err) return err.retype();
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

/// Parses `hello.notUsedYet` at [path] into [NotUsedYet].
Result<NotUsedYet> parseNotUsedYet(Object? raw, String path) {
  if (raw is! Map<String, Object?>) return badField(path, 'an object');
  List<UnusedEncoder>? encoders;
  if (raw.containsKey('encoders')) {
    final encPath = joinPath(path, 'encoders');
    final arr = raw['encoders'];
    if (arr is! List<Object?>) return badField(encPath, 'an array');
    encoders = <UnusedEncoder>[];
    for (var i = 0; i < arr.length; i++) {
      final itemPath = '$encPath[$i]';
      final item = arr[i];
      if (item is! Map<String, Object?>) return badField(itemPath, 'an object');
      final codec = requireString(item, 'codec', itemPath);
      if (codec case final Err<Object?> err) return err.retype();
      final profile = requireString(item, 'profile', itemPath);
      if (profile case final Err<Object?> err) return err.retype();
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
    if (dObj is! Map<String, Object?>) return badField(dPath, 'an object');
    final kind = requireString(dObj, 'kind', dPath);
    if (kind case final Err<Object?> err) return err.retype();
    final w = requireInt32(dObj, 'w', dPath);
    if (w case final Err<Object?> err) return err.retype();
    final h = requireInt32(dObj, 'h', dPath);
    if (h case final Err<Object?> err) return err.retype();
    final fps = requireInt32(dObj, 'fps', dPath);
    if (fps case final Err<Object?> err) return err.retype();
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
        if (id is! String) return badField(mcPath, 'an array of string arrays');
        ids.add(id);
      }
      multiCamera.add(ids);
    }
  }
  final lensPose = optionalBool(raw, 'lensPose', path);
  if (lensPose case final Err<Object?> err) return err.retype();
  final hdr10 = optionalBool(raw, 'hdr10', path);
  if (hdr10 case final Err<Object?> err) return err.retype();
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

import 'json_fields.dart';
import 'result.dart';

/// Reads a required object field.
Result<Map<String, Object?>> requireObject(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  final value = obj[key];
  if (value is! Map<String, Object?>) {
    return badField(path, 'an object');
  }
  return Ok(value);
}

/// Reads a required string array field.
Result<List<String>> requireStringList(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  final value = obj[key];
  if (value is! List<Object?>) {
    return badField(path, 'an array of strings');
  }
  final out = <String>[];
  for (final elem in value) {
    if (elem is! String) {
      return badField(path, 'an array of strings');
    }
    out.add(elem);
  }
  return Ok(out);
}

/// Reads a required 32-bit integer array field.
Result<List<int>> requireInt32List(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  final value = obj[key];
  if (value is! List<Object?>) {
    return badField(path, 'an array of integers');
  }
  final out = <int>[];
  for (final elem in value) {
    switch (asInt32(elem, path)) {
      case Ok(:final value):
        out.add(value);
      case final Err<int> err:
        return err.retype();
    }
  }
  return Ok(out);
}

/// Reads a required closed-set enum field using [fromWire].
Result<T> requireEnum<T>(
  Map<String, Object?> obj,
  String key,
  T? Function(String) fromWire,
  String expectedDesc, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  switch (requireString(obj, key, prefix)) {
    case final Err<String> err:
      return err.retype();
    case Ok(:final value):
      final parsed = fromWire(value);
      if (parsed == null) {
        return badField(path, expectedDesc);
      }
      return Ok(parsed);
  }
}

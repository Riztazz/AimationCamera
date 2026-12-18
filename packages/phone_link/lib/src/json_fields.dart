import 'result.dart';

const int _int32Min = -2147483648;
const int _int32Max = 2147483647;

/// Joins [prefix] and [key] into a dotted field path.
String joinPath(String prefix, String key) =>
    prefix.isEmpty ? key : '$prefix.$key';

/// Builds a `phone.message.field` error naming [path].
Err<T> badField<T>(String path, String expected) => Err(
  id: 'phone.message.field',
  message: "Control message field '$path' is missing or not $expected.",
  fix: 'Check the sender against AimationShared/phone-link/README.md.',
);

/// Validates [value] as a signed 64-bit integer (rejects doubles and strings).
Result<int> asInt64(Object? value, String path) {
  if (value is! int) {
    return badField(path, 'a signed 64-bit integer');
  }
  return Ok(value);
}

/// Validates [value] as a signed 32-bit integer.
Result<int> asInt32(Object? value, String path) {
  if (value is! int || value < _int32Min || value > _int32Max) {
    return badField(path, 'a 32-bit integer');
  }
  return Ok(value);
}

/// Validates [value] as a non-negative integer.
Result<int> asNonNegativeInt(Object? value, String path) {
  if (value is! int || value < 0) {
    return badField(path, 'a non-negative integer');
  }
  return Ok(value);
}

/// Validates [value] as a finite floating-point number.
Result<double> asFiniteDouble(Object? value, String path) {
  if (value is! num) {
    return badField(path, 'a finite number');
  }
  final d = value.toDouble();
  if (!d.isFinite) {
    return badField(path, 'a finite number');
  }
  return Ok(d);
}

/// Reads a required string field.
Result<String> requireString(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  final value = obj[key];
  if (value is! String) {
    return badField(path, 'a string');
  }
  return Ok(value);
}

/// Reads a required nullable string field.
Result<String?> requireNullableString(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'a string or null');
  }
  final value = obj[key];
  if (value != null && value is! String) {
    return badField(path, 'a string or null');
  }
  return Ok(value as String?);
}

/// Reads a required signed 64-bit integer field.
Result<int> requireInt64(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'an integer');
  }
  return asInt64(obj[key], path);
}

/// Reads a required non-negative integer field.
Result<int> requireNonNegativeInt(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'a non-negative integer');
  }
  return asNonNegativeInt(obj[key], path);
}

/// Reads a required signed 32-bit integer field.
Result<int> requireInt32(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'a 32-bit integer');
  }
  return asInt32(obj[key], path);
}

/// Reads a required nullable 32-bit integer field.
Result<int?> requireNullableInt32(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'an integer or null');
  }
  final value = obj[key];
  if (value == null) {
    return const Ok(null);
  }
  return asInt32(value, path);
}

/// Reads an optional 32-bit integer field.
Result<int?> optionalInt32(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  if (!obj.containsKey(key)) {
    return const Ok(null);
  }
  return asInt32(obj[key], joinPath(prefix, key));
}

/// Reads a required finite number field.
Result<double> requireNumber(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  if (!obj.containsKey(key)) {
    return badField(path, 'a finite number');
  }
  return asFiniteDouble(obj[key], path);
}

/// Reads an optional finite number field.
Result<double?> optionalNumber(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  if (!obj.containsKey(key)) {
    return const Ok(null);
  }
  return asFiniteDouble(obj[key], joinPath(prefix, key));
}

/// Reads a required boolean field.
Result<bool> requireBool(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  final path = joinPath(prefix, key);
  final value = obj[key];
  if (value is! bool) {
    return badField(path, 'a boolean');
  }
  return Ok(value);
}

/// Reads an optional boolean field.
Result<bool?> optionalBool(
  Map<String, Object?> obj,
  String key, [
  String prefix = '',
]) {
  if (!obj.containsKey(key)) {
    return const Ok(null);
  }
  final value = obj[key];
  if (value is! bool) {
    return badField(joinPath(prefix, key), 'a boolean');
  }
  return Ok(value);
}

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
      case Err(:final id, :final message, :final fix):
        return Err(id: id, message: message, fix: fix);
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
    case Err(:final id, :final message, :final fix):
      return Err(id: id, message: message, fix: fix);
    case Ok(:final value):
      final parsed = fromWire(value);
      if (parsed == null) {
        return badField(path, expectedDesc);
      }
      return Ok(parsed);
  }
}

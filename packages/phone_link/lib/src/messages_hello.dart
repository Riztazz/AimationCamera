import 'capabilities.dart';
import 'hello_encoders_read.dart';
import 'hello_lens_read.dart';
import 'json_collections.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'result.dart';

/// Parses a `hello` JSON object into [HelloMessage].
Result<ControlMessage> parseHelloMessage(Map<String, Object?> obj) {
  final app = requireString(obj, 'app');
  if (app case final Err<Object?> err) return err.retype();
  final protocol = requireInt32(obj, 'protocol');
  if (protocol case final Err<Object?> err) return err.retype();
  final shared = requireString(obj, 'shared');
  if (shared case final Err<Object?> err) return err.retype();
  final phoneId = requireString(obj, 'phoneId');
  if (phoneId case final Err<Object?> err) return err.retype();

  final devRes = requireObject(obj, 'device');
  if (devRes case final Err<Object?> err) return err.retype();
  final devObj = (devRes as Ok<Map<String, Object?>>).value;
  final platform = requireString(devObj, 'platform', 'device');
  if (platform case final Err<Object?> err) return err.retype();
  final model = requireString(devObj, 'model', 'device');
  if (model case final Err<Object?> err) return err.retype();
  final os = requireString(devObj, 'os', 'device');
  if (os case final Err<Object?> err) return err.retype();
  final name = requireString(devObj, 'name', 'device');
  if (name case final Err<Object?> err) return err.retype();

  final clock = requireEnum(
    obj,
    'clock',
    ClockKind.fromWire,
    "'sensor' or 'unknown'",
  );
  if (clock case final Err<Object?> err) return err.retype();
  final expires = requireNullableInt32(obj, 'expires_days');
  if (expires case final Err<Object?> err) return err.retype();

  final rawLenses = obj['lenses'];
  if (rawLenses is! List<Object?>) return badField('lenses', 'an array');
  final lenses = <Lens>[];
  for (var i = 0; i < rawLenses.length; i++) {
    final lensRes = parseLens(rawLenses[i], 'lenses[$i]');
    if (lensRes case final Err<Object?> err) return err.retype();
    lenses.add((lensRes as Ok<Lens>).value);
  }

  final rawEncoders = obj['encoders'];
  if (rawEncoders is! List<Object?>) return badField('encoders', 'an array');
  final encoders = <EncoderCapability>[];
  for (var i = 0; i < rawEncoders.length; i++) {
    final encRes = parseEncoder(rawEncoders[i], 'encoders[$i]');
    if (encRes case final Err<Object?> err) return err.retype();
    encoders.add((encRes as Ok<EncoderCapability>).value);
  }

  NotUsedYet? unused;
  if (obj.containsKey('notUsedYet')) {
    final uRes = parseNotUsedYet(obj['notUsedYet'], 'notUsedYet');
    if (uRes case final Err<Object?> err) return err.retype();
    unused = (uRes as Ok<NotUsedYet>).value;
  }

  final imuRes = requireObject(obj, 'imu');
  if (imuRes case final Err<Object?> err) return err.retype();
  final imuObj = (imuRes as Ok<Map<String, Object?>>).value;
  final gravity = requireBool(imuObj, 'gravity', 'imu');
  if (gravity case final Err<Object?> err) return err.retype();
  final gyroHz = requireInt32(imuObj, 'gyro_hz', 'imu');
  if (gyroHz case final Err<Object?> err) return err.retype();

  final status = requireStringList(obj, 'status');
  if (status case final Err<Object?> err) return err.retype();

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

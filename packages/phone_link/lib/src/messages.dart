import 'dart:convert';

import 'camera_controls.dart';
import 'capabilities.dart';
import 'message_types.dart';
import 'messages_hello_write.dart';
import 'messages_read.dart';
import 'result.dart';

part 'messages_camera.dart';
part 'messages_take.dart';
part 'messages_telemetry.dart';

/// Sealed root of all 18 control-socket JSON messages.
sealed class ControlMessage {
  const ControlMessage();

  /// Encodes this message as a canonical key-ordered JSON map.
  Map<String, Object?> toJson();

  /// Encodes this message as exact compact JSON text with no trailing newline.
  String toJsonString() => jsonEncode(toJson());

  /// Parses one control-socket JSON message.
  static Result<ControlMessage> parse(String text) =>
      parseControlMessageText(text);
}

/// Phone capability report sent first on `/control`.
final class HelloMessage extends ControlMessage {
  final String app;
  final int protocol;
  final String shared;
  final String phoneId;
  final DeviceInfo device;
  final ClockKind clock;
  final int? expiresDays;
  final List<Lens> lenses;
  final List<EncoderCapability> encoders;
  final NotUsedYet? notUsedYet;
  final ImuCapability imu;
  final List<String> status;

  const HelloMessage({
    required this.app,
    required this.protocol,
    required this.shared,
    required this.phoneId,
    required this.device,
    required this.clock,
    required this.expiresDays,
    required this.lenses,
    required this.encoders,
    this.notUsedYet,
    required this.imu,
    required this.status,
  });

  /// Returns a copy with overridden [protocol] and/or [shared] pin.
  HelloMessage copyWith({int? protocol, String? shared}) => HelloMessage(
    app: app,
    protocol: protocol ?? this.protocol,
    shared: shared ?? this.shared,
    phoneId: phoneId,
    device: device,
    clock: clock,
    expiresDays: expiresDays,
    lenses: lenses,
    encoders: encoders,
    notUsedYet: notUsedYet,
    imu: imu,
    status: status,
  );

  @override
  Map<String, Object?> toJson() => helloToJsonMap(this);
}

/// PC handshake reply to [HelloMessage].
final class WelcomeMessage extends ControlMessage {
  final int protocol;
  final String shared;
  final int ackSeq;
  final String? take;

  const WelcomeMessage({
    required this.protocol,
    required this.shared,
    required this.ackSeq,
    required this.take,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'welcome',
    'protocol': protocol,
    'shared': shared,
    'ackSeq': ackSeq,
    'take': take,
  };
}

/// Structured error message on `/control`.
final class ErrorMessage extends ControlMessage {
  final String id;
  final String message;
  final String fix;
  const ErrorMessage({
    required this.id,
    required this.message,
    required this.fix,
  });
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'error',
    'id': id,
    'message': message,
    'fix': fix,
  };
}

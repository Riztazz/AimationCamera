import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Result;

import 'camera_api.g.dart';
import 'camera_models.dart';

/// Link boundary between the Flutter UI and `packages/phone_link`.
abstract interface class LinkClient {
  /// Stream of control and connection events from AImation.
  Stream<LinkEvent> get events;

  /// Latest welcome received since connect, or null.
  LinkWelcome? get lastWelcome;

  /// Latest configure received since connect, or null.
  LinkConfigure? get lastConfigure;

  /// Latest set received since connect, or null.
  LinkSet? get lastSet;

  /// Pending record received since connect before Live subscribed, or null.
  LinkRecord? get lastRecord;

  /// Latest calibration command received since connect, or null.
  LinkCalibrate? get lastCalibrate;

  /// Active upload metadata if a `stream=1` upload is running, or null.
  LinkUploadStarted? get activeUpload;

  /// Latest error refusal received since connect, or null.
  LinkError? get lastError;

  /// Disconnect event received since connect, or null.
  LinkDisconnected? get lastDisconnected;

  /// Latest status sample emitted by the link, or null.
  LinkStatus? get lastStatus;

  /// Whether the WebSocket link is currently open.
  bool get isConnected;

  /// Whether an exclusive `stream=1` upload is currently active.
  bool get isUploading;

  /// Display name of the connected PC.
  String get pcName;

  /// Opens the TLS WebSocket link and sends the initial [hello] report.
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  );

  /// Sends an updated `hello` capability report after a Settings switch change.
  Future<Result<void>> sendHello(Map<String, Object?> hello);

  /// Sends one encoded frame to AImation.
  Future<Result<void>> sendFrame(EncodedFrame frame);

  /// Sends the camera's [settings] reply as a `settings` message.
  Future<Result<void>> sendSettings(
    pl.SettingsMessage settings, {
    int? replyTo,
  });

  /// Sends a correlated Protocol v2 `cmdAck` reply.
  Future<Result<void>> sendCmdAck({
    required int? replyTo,
    required bool ok,
    String? id,
    String? message,
    String? fix,
  });

  /// Sends a `stopped` notification with optional correlated [replyTo].
  Future<Result<void>> sendStopped({
    int? replyTo,
    required String take,
    required int lastSeq,
  });

  /// Sends a failure on the phone as an `error` message.
  Future<Result<void>> sendError({
    int? replyTo,
    required String id,
    required String message,
    required String fix,
  });

  /// Sends a batch of 100 Hz calibration gyroscope samples as a `gyro` message.
  Future<Result<void>> sendGyro(List<pl.GyroSample> samples);

  /// Sends a stateless remote recording [action] triggered by [source] on the phone.
  Future<Result<void>> sendTrigger(
    pl.TriggerAction action,
    pl.TriggerSource source,
  );

  /// Sends the current locally stored takes list as `takesList`.
  Future<Result<void>> sendTakesList();

  /// Requests that the PC initiate a `stream=1` upload for [take].
  Future<Result<void>> sendUploadRequest(String take);

  /// Requests abort of an active `stream=1` upload for [take].
  Future<Result<void>> sendUploadAbort(String take);

  /// Stops any active linked take locally and finalizes it in `TakeStore`.
  void stopLocalAndSave();

  /// Records an info-level app log line to forward over the link.
  void logInfo(String line);

  /// Records a warning-level app log line to forward over the link.
  void logWarn(String line);

  /// Arms recording for [take] after any pending camera configure completes.
  void beginTake(String take, {pl.SettingsMessage? settings});

  /// Closes the link cleanly.
  Future<Result<void>> disconnect();
}

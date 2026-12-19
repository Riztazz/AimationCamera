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

  /// Latest error refusal received since connect, or null.
  LinkError? get lastError;

  /// Disconnect event received since connect, or null.
  LinkDisconnected? get lastDisconnected;

  /// Latest status sample emitted by the link, or null.
  LinkStatus? get lastStatus;

  /// Whether the WebSocket link is currently open.
  bool get isConnected;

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
  Future<Result<void>> sendSettings(pl.SettingsMessage settings);

  /// Sends a failure on the phone as an `error` message.
  Future<Result<void>> sendError({
    required String id,
    required String message,
    required String fix,
  });

  /// Records an info-level app log line to forward over the link.
  void logInfo(String line);

  /// Records a warning-level app log line to forward over the link.
  void logWarn(String line);

  /// Arms recording for [take] after any pending camera configure completes.
  void beginTake(String take);

  /// Closes the link cleanly.
  Future<Result<void>> disconnect();
}

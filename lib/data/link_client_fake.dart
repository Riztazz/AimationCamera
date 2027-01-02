import 'dart:async';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok, Result;

import 'camera_api.g.dart';
import 'camera_models.dart';
import 'link_client.dart';
import 'link_control_map.dart';

/// In-memory fake link used in unit tests and desktop preview.
final class FakeLinkClient implements LinkClient {
  /// Creates a fake link client.
  FakeLinkClient();

  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  final LinkEventCache _cache = LinkEventCache();
  bool _connected = false;
  bool _uploading = false;
  String _pcName = 'DESKTOP';

  /// Last `hello` payload sent by the UI.
  Map<String, Object?>? lastHello;

  /// Count of frames passed to [sendFrame].
  int sentFrames = 0;

  /// Most recent frame passed to [sendFrame], or null if none.
  EncodedFrame? lastFrame;

  /// Each `settings` reply passed to [sendSettings], oldest first.
  final List<pl.SettingsMessage> sentSettings = <pl.SettingsMessage>[];

  /// Each `cmdAck` passed to [sendCmdAck], oldest first.
  final List<pl.CmdAckMessage> sentCmdAcks = <pl.CmdAckMessage>[];

  /// Each `stopped` passed to [sendStopped], oldest first.
  final List<pl.StoppedMessage> sentStopped = <pl.StoppedMessage>[];

  /// Each `error` passed to [sendError], oldest first.
  final List<({int? replyTo, String id, String message, String fix})>
  sentErrors = <({int? replyTo, String id, String message, String fix})>[];

  /// Each calibration gyro batch passed to [sendGyro], oldest first.
  final List<List<pl.GyroSample>> sentGyros = <List<pl.GyroSample>>[];

  /// Each remote trigger passed to [sendTrigger], oldest first.
  final List<pl.TriggerMessage> sentTriggers = <pl.TriggerMessage>[];

  /// Number of [sendTakesList] calls.
  int sentTakesListCount = 0;

  /// Each take requested via [sendUploadRequest], oldest first.
  final List<String> sentUploadRequests = <String>[];

  /// Each take aborted via [sendUploadAbort], oldest first.
  final List<String> sentUploadAborts = <String>[];

  /// Number of [stopLocalAndSave] calls.
  int stopLocalAndSaveCalls = 0;

  /// Each app log line written via [logInfo] or [logWarn], oldest first.
  final List<({pl.LogLevel level, String line})> logs =
      <({pl.LogLevel level, String line})>[];

  /// Each take armed via [beginTake], oldest first.
  final List<String> begunTakes = <String>[];

  /// Optional error returned by [sendUploadRequest] in tests.
  Result<void>? uploadRequestError;

  @override
  Stream<LinkEvent> get events => _events.stream;

  @override
  LinkWelcome? get lastWelcome => _cache.lastWelcome;

  @override
  LinkConfigure? get lastConfigure => _cache.lastConfigure;

  @override
  LinkSet? get lastSet => _cache.lastSet;

  @override
  LinkRecord? get lastRecord => _cache.lastRecord;

  @override
  LinkCalibrate? get lastCalibrate => _cache.lastCalibrate;

  @override
  LinkUploadStarted? get activeUpload => _cache.activeUpload;

  @override
  LinkError? get lastError => _cache.lastError;

  @override
  LinkDisconnected? get lastDisconnected => _cache.lastDisconnected;

  @override
  LinkStatus? get lastStatus => _cache.lastStatus;

  @override
  bool get isConnected => _connected;

  @override
  bool get isUploading => _uploading;

  @override
  String get pcName => _pcName;

  @override
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  ) async {
    _cache.clear();
    _connected = true;
    _uploading = false;
    _pcName = pairing.pcName;
    lastHello = hello;
    emit(LinkWelcome(pcName: _pcName));
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendHello(Map<String, Object?> hello) async {
    lastHello = hello;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendFrame(EncodedFrame frame) async {
    sentFrames++;
    lastFrame = frame;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendSettings(
    pl.SettingsMessage settings, {
    int? replyTo,
  }) async {
    sentSettings.add(withSettingsReplyTo(settings, replyTo));
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendCmdAck({
    required int? replyTo,
    required bool ok,
    String? id,
    String? message,
    String? fix,
  }) async {
    sentCmdAcks.add(
      pl.CmdAckMessage(
        replyTo: replyTo,
        ok: ok,
        id: id,
        message: message,
        fix: fix,
      ),
    );
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendStopped({
    int? replyTo,
    required String take,
    required int lastSeq,
  }) async {
    sentStopped.add(
      pl.StoppedMessage(replyTo: replyTo, take: take, lastSeq: lastSeq),
    );
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendError({
    int? replyTo,
    required String id,
    required String message,
    required String fix,
  }) async {
    sentErrors.add((replyTo: replyTo, id: id, message: message, fix: fix));
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendGyro(List<pl.GyroSample> samples) async {
    sentGyros.add(samples);
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendTrigger(
    pl.TriggerAction action,
    pl.TriggerSource source,
  ) async {
    sentTriggers.add(pl.TriggerMessage(action: action, source: source));
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendTakesList() async {
    sentTakesListCount++;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendUploadRequest(String take) async {
    if (uploadRequestError case final err?) return err;
    sentUploadRequests.add(take);
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendUploadAbort(String take) async {
    sentUploadAborts.add(take);
    if (_uploading) {
      emit(LinkUploadEnded(take: take, aborted: true));
    }
    return const Ok<void>(null);
  }

  @override
  void stopLocalAndSave() {
    stopLocalAndSaveCalls++;
  }

  @override
  void logInfo(String line) => logs.add((level: pl.LogLevel.info, line: line));

  @override
  void logWarn(String line) => logs.add((level: pl.LogLevel.warn, line: line));

  @override
  void beginTake(String take, {pl.SettingsMessage? settings}) =>
      begunTakes.add(take);

  @override
  Future<Result<void>> disconnect() async {
    _connected = false;
    _uploading = false;
    _cache.clear();
    emit(const LinkDisconnected('Disconnected by user.'));
    return const Ok<void>(null);
  }

  /// Injects a synthetic [event] in tests or desktop demos.
  void emit(LinkEvent event) {
    switch (event) {
      case LinkDisconnected():
        _connected = false;
        _uploading = false;
      case LinkUploadStarted():
        _uploading = true;
      case LinkUploadEnded():
        _uploading = false;
      case _:
        break;
    }
    _cache.record(event);
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  /// Closes the event stream.
  Future<void> dispose() => _events.close();
}

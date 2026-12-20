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
  String _pcName = 'DESKTOP';

  /// Last `hello` payload sent by the UI.
  Map<String, Object?>? lastHello;

  /// Count of frames passed to [sendFrame].
  int sentFrames = 0;

  /// Most recent frame passed to [sendFrame], or null if none.
  EncodedFrame? lastFrame;

  /// Each `settings` reply passed to [sendSettings], oldest first.
  final List<pl.SettingsMessage> sentSettings = <pl.SettingsMessage>[];

  /// Each `error` passed to [sendError], oldest first.
  final List<({String id, String message, String fix})> sentErrors =
      <({String id, String message, String fix})>[];

  /// Each app log line written via [logInfo] or [logWarn], oldest first.
  final List<({pl.LogLevel level, String line})> logs =
      <({pl.LogLevel level, String line})>[];

  /// Each take armed via [beginTake], oldest first.
  final List<String> begunTakes = <String>[];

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
  LinkError? get lastError => _cache.lastError;

  @override
  LinkDisconnected? get lastDisconnected => _cache.lastDisconnected;

  @override
  LinkStatus? get lastStatus => _cache.lastStatus;

  @override
  bool get isConnected => _connected;

  @override
  String get pcName => _pcName;

  @override
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  ) async {
    _cache.clear();
    _connected = true;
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
  Future<Result<void>> sendSettings(pl.SettingsMessage settings) async {
    sentSettings.add(settings);
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendError({
    required String id,
    required String message,
    required String fix,
  }) async {
    sentErrors.add((id: id, message: message, fix: fix));
    return const Ok<void>(null);
  }

  @override
  void logInfo(String line) => logs.add((level: pl.LogLevel.info, line: line));

  @override
  void logWarn(String line) => logs.add((level: pl.LogLevel.warn, line: line));

  @override
  void beginTake(String take) => begunTakes.add(take);

  @override
  Future<Result<void>> disconnect() async {
    _connected = false;
    _cache.clear();
    emit(const LinkDisconnected('Disconnected by user.'));
    return const Ok<void>(null);
  }

  /// Injects a synthetic [event] in tests or desktop demos.
  void emit(LinkEvent event) {
    if (event is LinkDisconnected) {
      _connected = false;
    }
    _cache.record(event);
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  /// Closes the event stream.
  Future<void> dispose() => _events.close();
}

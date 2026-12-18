import 'dart:async';

import '../core/result.dart';
import 'camera_api.g.dart';
import 'camera_models.dart';
import 'link_repository.dart';

/// In-memory fake link used in unit tests and desktop preview before A3.
final class FakeLinkClient implements LinkClient {
  /// Creates a fake link client.
  FakeLinkClient();

  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  bool _connected = false;
  String _pcName = 'DESKTOP';

  /// Last `hello` payload sent by the UI.
  Map<String, Object?>? lastHello;

  /// Count of frames passed to [sendFrame].
  int sentFrames = 0;

  /// Each `settings` reply passed to [sendSettings], oldest first.
  final List<Map<String, Object?>> sentSettings = <Map<String, Object?>>[];

  /// Each `error` passed to [sendError], oldest first.
  final List<({String id, String message, String fix})> sentErrors =
      <({String id, String message, String fix})>[];

  @override
  Stream<LinkEvent> get events => _events.stream;

  @override
  bool get isConnected => _connected;

  @override
  String get pcName => _pcName;

  @override
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  ) async {
    _connected = true;
    _pcName = pairing.pcName;
    lastHello = hello;
    _events.add(LinkWelcome(pcName: _pcName));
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
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> sendSettings(Map<String, Object?> settings) async {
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
  Future<Result<void>> disconnect() async {
    _connected = false;
    _events.add(const LinkDisconnected('Disconnected by user.'));
    return const Ok<void>(null);
  }

  /// Injects a synthetic [event] in tests or desktop demos.
  void emit(LinkEvent event) {
    if (event is LinkDisconnected) {
      _connected = false;
    }
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  /// Closes the event stream.
  Future<void> dispose() => _events.close();
}

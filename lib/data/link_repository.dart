import 'dart:async';

import '../core/result.dart';
import 'camera_api.g.dart';
import 'camera_models.dart';

/// Link boundary between the Flutter UI and `packages/phone_link`.
abstract interface class LinkClient {
  /// Stream of control and connection events from AImation.
  Stream<LinkEvent> get events;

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

  /// Closes the link cleanly.
  Future<Result<void>> disconnect();
}

/// In-memory fake link used in unit tests and on Windows until C2 lands.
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

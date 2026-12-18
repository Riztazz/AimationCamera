import 'dart:async';
import 'dart:convert';

import 'package:phone_link/phone_link.dart' as pl;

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

/// Real TLS WebSocket link backed by `packages/phone_link`'s [pl.PhoneLinkClient].
final class LinkRepository implements LinkClient {
  /// Creates a link repository.
  LinkRepository();

  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  pl.PhoneLinkClient? _client;
  StreamSubscription<pl.ControlMessage>? _sub;
  String _pcName = 'DESKTOP';
  int _nextSeq = 1;

  @override
  Stream<LinkEvent> get events => _events.stream;

  @override
  bool get isConnected => _client != null;

  @override
  String get pcName => _pcName;

  @override
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  ) async {
    await disconnect();
    final targetResult = pl.parseLinkAddress(pairing.address);
    final pl.LinkTarget target;
    switch (targetResult) {
      case pl.Err(:final id, :final message, :final fix):
        return Err<void>(id: id, message: message, fix: fix);
      case pl.Ok(:final value):
        target = value;
    }

    final helloMsg = _parseHello(hello);
    if (helloMsg case Err(:final id, :final message, :final fix)) {
      return Err<void>(id: id, message: message, fix: fix);
    }
    final connResult = await pl.PhoneLinkClient.connect(
      target: target,
      hello: (helloMsg as Ok<pl.HelloMessage>).value,
    );
    switch (connResult) {
      case pl.Err(:final id, :final message, :final fix):
        return Err<void>(id: id, message: message, fix: fix);
      case pl.Ok(:final value):
        _client = value;
        _pcName = pairing.pcName;
        _nextSeq = 1;
        _sub = value.incoming.listen(
          _onControlMessage,
          onDone: () {
            _client = null;
            if (!_events.isClosed) {
              _events.add(const LinkDisconnected('Link closed by AImation.'));
            }
          },
        );
        return const Ok<void>(null);
    }
  }

  @override
  Future<Result<void>> sendHello(Map<String, Object?> hello) async {
    final client = _client;
    if (client == null) {
      return const Err<void>(
        id: 'link.closed',
        message: 'Link is not connected.',
        fix: 'Pair with AImation first.',
      );
    }
    final helloMsg = _parseHello(hello);
    return switch (helloMsg) {
      Err(:final id, :final message, :final fix) => Err<void>(
        id: id,
        message: message,
        fix: fix,
      ),
      Ok(:final value) => _mapResult(client.sendControl(value)),
    };
  }

  @override
  Future<Result<void>> sendFrame(EncodedFrame frame) async {
    final client = _client;
    if (client == null) {
      return const Err<void>(
        id: 'link.closed',
        message: 'Link is not connected.',
        fix: 'Pair with AImation first.',
      );
    }
    final kind = pl.FrameKind.fromWire(frame.kind) ?? pl.FrameKind.delta;
    final header = pl.FrameHeader(
      stream: frame.stream,
      kind: kind,
      flags: frame.flags,
      seq: _nextSeq++,
      frameIndex: frame.frameIndex,
      captureTimeNs: frame.captureTimeNs,
      exposureNs: frame.exposureNs,
      iso: frame.iso,
      lensPosition: frame.lensPosition,
      fx: frame.fx,
      fy: frame.fy,
      cx: frame.cx,
      cy: frame.cy,
      zoom: frame.zoom,
      widthPx: frame.width,
      heightPx: frame.height,
      gravity: (frame.gravityX, frame.gravityY, frame.gravityZ),
      rotationRateRadPerS: (
        frame.rotationRateX,
        frame.rotationRateY,
        frame.rotationRateZ,
      ),
      payloadBytes: frame.bytes.length,
    );
    return _mapResult(client.sendMediaFrame(header, frame.bytes));
  }

  @override
  Future<Result<void>> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    final client = _client;
    _client = null;
    if (client != null) {
      await client.close();
      if (!_events.isClosed) {
        _events.add(const LinkDisconnected('Disconnected by user.'));
      }
    }
    return const Ok<void>(null);
  }

  /// Closes the event stream and underlying link.
  Future<void> dispose() async {
    await disconnect();
    await _events.close();
  }

  void _onControlMessage(pl.ControlMessage msg) {
    if (_events.isClosed) return;
    switch (msg) {
      case pl.WelcomeMessage(:final take):
        _events.add(LinkWelcome(pcName: _pcName, activeTake: take));
      case pl.ConfigureMessage():
        _events.add(
          LinkConfigure(
            CameraConfig(
              lens: msg.lens,
              width: msg.widthPx,
              height: msg.heightPx,
              fps: msg.fps,
              mbps: msg.mbps,
              keyIntervalS: msg.keyIntervalS,
            ),
          ),
        );
      case pl.SetMessage():
        _events.add(LinkSet(_mapControls(msg)));
      case pl.RecordMessage(:final take):
        _events.add(LinkRecord(take));
      case pl.StopMessage(:final take):
        _events.add(LinkStop(take));
      case pl.CueMessage(:final kind, :final count):
        final cue = switch (kind) {
          pl.CueKind.countdown => CueCountdown(count ?? 3),
          pl.CueKind.start => const CueStart(),
          pl.CueKind.stop => const CueStop(),
        };
        _events.add(LinkCue(cue));
      default:
        break;
    }
  }

  CameraControls _mapControls(pl.SetMessage msg) {
    final (focusMode, focusPos) = switch (msg.focus) {
      null => (null, null),
      pl.FocusAuto() => ('auto', null),
      pl.FocusLocked() => ('locked', null),
      pl.FocusPosition(:final position) => ('position', position),
    };
    final (shutterMode, capS, fixedS) = switch (msg.shutter) {
      null => (null, null, null),
      pl.ShutterAuto() => ('auto', null, null),
      pl.ShutterCap(:final capS) => ('cap', capS, null),
      pl.ShutterFixed(:final fixedS) => ('fixed', null, fixedS),
    };
    final (isoMode, isoVal) = switch (msg.iso) {
      null => (null, null),
      pl.IsoAuto() => ('auto', null),
      pl.IsoFixed(:final iso) => ('fixed', iso),
    };
    return CameraControls(
      zoom: msg.zoom,
      focusMode: focusMode,
      focusPosition: focusPos,
      shutterMode: shutterMode,
      shutterCapS: capS,
      shutterFixedS: fixedS,
      isoMode: isoMode,
      isoValue: isoVal,
      whiteBalanceMode: msg.whiteBalance?.wire,
      torch: msg.torch,
    );
  }

  Result<pl.HelloMessage> _parseHello(Map<String, Object?> hello) {
    final parsed = pl.ControlMessage.parse(jsonEncode(hello));
    return switch (parsed) {
      pl.Ok(value: final pl.HelloMessage msg) => Ok<pl.HelloMessage>(msg),
      pl.Ok() => const Err<pl.HelloMessage>(
        id: 'link.hello',
        message: 'Capability payload did not parse as a hello message.',
        fix: 'Check CameraBackend.scan output.',
      ),
      pl.Err(:final id, :final message, :final fix) => Err<pl.HelloMessage>(
        id: id,
        message: message,
        fix: fix,
      ),
    };
  }

  Result<void> _mapResult(pl.Result<void> result) => switch (result) {
    pl.Ok() => const Ok<void>(null),
    pl.Err(:final id, :final message, :final fix) => Err<void>(
      id: id,
      message: message,
      fix: fix,
    ),
  };
}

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

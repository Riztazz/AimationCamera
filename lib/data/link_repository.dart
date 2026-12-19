import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';
import 'camera_models.dart';
import 'link_control_map.dart';

export 'link_client_fake.dart';

const _closedErr = Err<void>(
  id: 'link.closed',
  message: 'Link is not connected.',
  fix: 'Pair with AImation first.',
);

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

  /// Latest error refusal received since connect, or null.
  LinkError? get lastError;

  /// Disconnect event received since connect, or null.
  LinkDisconnected? get lastDisconnected;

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

  /// Closes the link cleanly.
  Future<Result<void>> disconnect();
}

/// Real TLS WebSocket link backed by `packages/phone_link`'s [pl.TakeLink].
///
/// The link reconnects after a drop: recorded frames spool to [spoolDir]
/// while it is down and resend once AImation welcomes the phone back. One
/// [pl.TakeRecorder] lives as long as the repository, so its seq and its
/// ended take carry over to every new link.
final class LinkRepository implements LinkClient {
  /// Creates a link repository that spools recorded frames in [spoolDir], by
  /// default `phone_link_spool` in the app's temporary folder.
  LinkRepository({Directory? spoolDir})
    : spoolDir =
          spoolDir ??
          Directory(
            '${Directory.systemTemp.path}${Platform.pathSeparator}phone_link_spool',
          );

  /// Folder of the spool files of unsaved recorded frames.
  final Directory spoolDir;

  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  final LinkEventCache _cache = LinkEventCache();
  pl.TakeLink? _client;
  StreamSubscription<pl.ControlMessage>? _sub;
  String _pcName = 'DESKTOP';
  final pl.TakeRecorder _takes = pl.TakeRecorder();

  @override
  Stream<LinkEvent> get events => _events.stream;

  @override
  LinkWelcome? get lastWelcome => _cache.lastWelcome;

  @override
  LinkConfigure? get lastConfigure => _cache.lastConfigure;

  @override
  LinkSet? get lastSet => _cache.lastSet;

  @override
  LinkError? get lastError => _cache.lastError;

  @override
  LinkDisconnected? get lastDisconnected => _cache.lastDisconnected;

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
    _cache.clear();
    final targetResult = pl.parseLinkAddress(pairing.address);
    if (targetResult case final Err<pl.LinkTarget> err) {
      return err.retype();
    }
    final helloMsg = _parseHello(hello);
    if (helloMsg case final Err<pl.HelloMessage> err) {
      return err.retype();
    }
    final connResult = await pl.TakeLink.connect(
      target: (targetResult as Ok<pl.LinkTarget>).value,
      hello: (helloMsg as Ok<pl.HelloMessage>).value,
      takes: _takes,
      spoolDir: spoolDir,
    );
    switch (connResult) {
      case final Err<pl.TakeLink> err:
        return err.retype();
      case Ok(:final value):
        _client = value;
        _pcName = pairing.pcName;
        _sub = value.client.incoming.listen(
          (msg) {
            final event = mapControlMessage(msg, pcName: _pcName);
            if (event != null) _emit(event);
          },
          onDone: () {
            _client = null;
            _emit(
              LinkDisconnected(
                value.refusal?.message ?? 'Link closed by AImation.',
              ),
            );
          },
        );
        return const Ok<void>(null);
    }
  }

  @override
  Future<Result<void>> sendHello(Map<String, Object?> hello) async =>
      switch (_parseHello(hello)) {
        final Err<pl.HelloMessage> err => err.retype(),
        Ok(:final value) => _sendControl(value),
      };

  @override
  Future<Result<void>> sendSettings(pl.SettingsMessage settings) async =>
      _sendControl(settings);

  @override
  Future<Result<void>> sendError({
    required String id,
    required String message,
    required String fix,
  }) async => _sendControl(pl.ErrorMessage(id: id, message: message, fix: fix));

  @override
  Future<Result<void>> sendFrame(EncodedFrame frame) async =>
      _withClient((client) {
        final kind = pl.FrameKind.fromWire(frame.kind) ?? pl.FrameKind.delta;
        final header = pl.FrameHeader(
          stream: frame.stream,
          kind: kind,
          flags: frame.flags,
          seq: 0,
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
        return client.sendFrame(header, frame.bytes);
      });

  @override
  Future<Result<void>> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    final client = _client;
    _client = null;
    _cache.clear();
    if (client != null) {
      await client.close();
      _emit(const LinkDisconnected('Disconnected by user.'));
    }
    return const Ok<void>(null);
  }

  /// Closes the event stream and underlying link.
  Future<void> dispose() async {
    await disconnect();
    await _events.close();
  }

  Result<void> _sendControl(pl.ControlMessage message) =>
      _withClient((link) => link.client.sendControl(message));

  Result<void> _withClient(Result<void> Function(pl.TakeLink link) send) {
    final client = _client;
    if (client == null) return _closedErr;
    return send(client);
  }

  void _emit(LinkEvent event) {
    _cache.record(event);
    if (!_events.isClosed) {
      _events.add(event);
    }
  }

  Result<pl.HelloMessage> _parseHello(Map<String, Object?> hello) {
    final parsed = pl.ControlMessage.parse(jsonEncode(hello));
    return switch (parsed) {
      Ok(value: final pl.HelloMessage msg) => Ok<pl.HelloMessage>(msg),
      Ok() => const Err<pl.HelloMessage>(
        id: 'link.hello',
        message: 'Capability payload did not parse as a hello message.',
        fix: 'Check CameraBackend.scan output.',
      ),
      final Err<pl.ControlMessage> err => err.retype(),
    };
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';
import 'camera_models.dart';
import 'host_clock.dart';
import 'link_control_map.dart';
import 'link_status_poller.dart';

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
  /// Creates a link repository that spools recorded frames in [spoolDir],
  /// aligns its clock to [readHostTimeNs], polls [readDeviceStatus] every
  /// [statusInterval], and forwards app log lines through [log].
  LinkRepository({
    Directory? spoolDir,
    Future<Result<DeviceStatus>> Function()? readDeviceStatus,
    this._readHostTimeNs,
    pl.PhoneLog? log,
    Duration statusInterval = pl.statusEvery,
    this._wsPort,
  }) : spoolDir =
           spoolDir ??
           Directory(
             '${Directory.systemTemp.path}${Platform.pathSeparator}phone_link_spool',
           ),
       _clock = HostClock(),
       _poller = LinkStatusPoller(
         readDeviceStatus: readDeviceStatus,
         interval: statusInterval,
       ) {
    _log = log ?? pl.PhoneLog(clock: _clock);
  }

  /// Folder of the spool files of unsaved recorded frames.
  final Directory spoolDir;

  final Future<Result<int>> Function()? _readHostTimeNs;
  final int? _wsPort;
  final HostClock _clock;
  late final pl.PhoneLog _log;
  final LinkStatusPoller _poller;
  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  final LinkEventCache _cache = LinkEventCache();
  final pl.TakeRecorder _takes = pl.TakeRecorder();

  pl.TakeLink? _client;
  StreamSubscription<pl.ControlMessage>? _sub;
  StreamSubscription<pl.LinkConnectionState>? _stateSub;
  String _pcName = 'DESKTOP';
  bool _wasReconnecting = false;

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
  LinkStatus? get lastStatus => _cache.lastStatus;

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
    _log.info('link: connecting to ${pairing.pcName}');
    final targetResult = _wsPort == null
        ? pl.parseLinkAddress(pairing.address)
        : pl.parseLinkAddress(pairing.address, wsPort: _wsPort);
    if (targetResult case final Err<pl.LinkTarget> err) {
      _log.warn('link: bad address (${err.id}): ${err.message}');
      return err.retype();
    }
    final helloMsg = _parseHello(hello);
    if (helloMsg case final Err<pl.HelloMessage> err) {
      _log.warn('link: bad hello (${err.id}): ${err.message}');
      return err.retype();
    }
    if (_readHostTimeNs != null) {
      await _clock.syncWith(_readHostTimeNs);
    }
    await _poller.prime();
    final parsedHello = (helloMsg as Ok<pl.HelloMessage>).value;
    final connResult = await pl.TakeLink.connect(
      target: (targetResult as Ok<pl.LinkTarget>).value,
      hello: parsedHello,
      takes: _takes,
      spoolDir: spoolDir,
      clock: _clock,
      readFreeStorageBytes: () => _poller.freeStorageBytes,
      log: _log,
    );
    switch (connResult) {
      case final Err<pl.TakeLink> err:
        _log.warn('link: connect failed (${err.id}): ${err.message}');
        return err.retype();
      case Ok(:final value):
        _attachLink(value, pairing.pcName, parsedHello.expiresDays);
        return const Ok<void>(null);
    }
  }

  void _attachLink(pl.TakeLink link, String name, int? expiresDays) {
    _client = link;
    _pcName = name;
    _wasReconnecting = false;
    _log.info('link: connected to $_pcName');
    _stateSub = link.client.connectionStates.listen(_onConnectionState);
    _sub = link.client.incoming.listen(
      _onIncomingMessage,
      onDone: () {
        _poller.stop();
        _client = null;
        final reason = link.refusal?.message ?? 'Link closed by AImation.';
        _log.info('link: closed ($reason)');
        _emit(LinkDisconnected(reason));
      },
    );
    _poller.start(
      link: link,
      clock: _clock,
      expiresDays: expiresDays,
      onStatus: _emit,
      onWarn: _log.warn,
    );
  }

  void _onConnectionState(pl.LinkConnectionState state) {
    switch (state) {
      case pl.LinkConnectionState.reconnecting:
        _wasReconnecting = true;
        _log.warn('link: reconnecting to $_pcName');
      case pl.LinkConnectionState.connected:
        if (_wasReconnecting) {
          _wasReconnecting = false;
          _log.info('link: reconnected to $_pcName');
        }
      case pl.LinkConnectionState.closed:
        _wasReconnecting = false;
        _poller.stop();
    }
  }

  void _onIncomingMessage(pl.ControlMessage msg) {
    switch (msg) {
      case pl.WelcomeMessage(:final take):
        final suffix = take == null ? '' : ' (active take $take)';
        _log.info('link: welcomed by $_pcName$suffix');
      case pl.ErrorMessage(:final id, :final message):
        _log.warn('link: PC error ($id): $message');
      case _:
        break;
    }
    final event = mapControlMessage(msg, pcName: _pcName);
    if (event != null) _emit(event);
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
  void logInfo(String line) => _log.info(line);

  @override
  void logWarn(String line) => _log.warn(line);

  @override
  Future<Result<void>> sendFrame(EncodedFrame frame) async =>
      _withClient((client) {
        final kind = pl.FrameKind.fromWire(frame.kind) ?? pl.FrameKind.delta;
        if (kind == pl.FrameKind.key || kind == pl.FrameKind.delta) {
          _poller.onVideoFrame();
        }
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
    _poller.stop();
    await _stateSub?.cancel();
    _stateSub = null;
    await _sub?.cancel();
    _sub = null;
    final client = _client;
    _client = null;
    _cache.clear();
    if (client != null) {
      _log.info('link: disconnected by user');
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

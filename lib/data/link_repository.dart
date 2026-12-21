import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';
import 'camera_models.dart';
import 'host_clock.dart';
import 'link_client.dart';
import 'link_control_map.dart';
import 'link_status_poller.dart';

export 'link_client_fake.dart';

const _closedErr = Err<void>(
  id: 'link.closed',
  message: 'Link is not connected.',
  fix: 'Pair with AImation first.',
);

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
  StreamSubscription<pl.Err<Object?>>? _errorSub;
  pl.Err<Object?>? _lastClientError;
  pl.SettingsMessage? _lastSettings;
  int? _expiresDays;
  String _pcName = 'DESKTOP';
  bool _wasReconnecting = false;
  bool _disposed = false;
  int _connectGen = 0;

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
  bool get isConnected => _client != null;

  @override
  String get pcName => _pcName;

  @override
  Future<Result<void>> connect(
    PairingRecord pairing,
    Map<String, Object?> hello,
  ) async {
    if (_disposed) return _closedErr;
    await disconnect();
    if (_disposed) return _closedErr;
    final gen = ++_connectGen;
    _cache.clear();
    if (_readHostTimeNs != null) {
      if (await _clock.syncWith(_readHostTimeNs) case Err(
        :final id,
        :final message,
      )) {
        _log.warn('clock: sync failed ($id): $message');
      }
      if (_disposed || gen != _connectGen) return _closedErr;
    }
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
    await _poller.prime(onWarn: _log.warn);
    if (_disposed || gen != _connectGen) return _closedErr;
    final parsedHello = (helloMsg as Ok<pl.HelloMessage>).value;
    final connResult = await pl.TakeLink.connect(
      target: (targetResult as Ok<pl.LinkTarget>).value,
      hello: parsedHello,
      takes: _takes,
      storeDir: spoolDir,
      deferRecord: true,
      clock: _clock,
      readFreeStorageBytes: () => _poller.freeStorageBytes,
      log: _log,
      fallbackUploadSettings: () => _lastSettings,
    );
    switch (connResult) {
      case final Err<pl.TakeLink> err:
        _log.warn('link: connect failed (${err.id}): ${err.message}');
        return err.retype();
      case Ok(:final value):
        if (_disposed || gen != _connectGen) {
          await value.close();
          return _closedErr;
        }
        _attachLink(value, pairing.pcName, parsedHello.expiresDays);
        return const Ok<void>(null);
    }
  }

  void _attachLink(pl.TakeLink link, String name, int? expiresDays) {
    _client = link;
    _pcName = name;
    _expiresDays = expiresDays;
    _lastClientError = null;
    _wasReconnecting = false;
    _log.info('link: connected to $_pcName');
    _stateSub = link.client.connectionStates.listen(_onConnectionState);
    _errorSub = link.client.errors.listen((err) {
      _lastClientError = err;
      _log.warn('link: error (${err.id}): ${err.message}');
      _emit(LinkError(id: err.id, message: err.message, fix: err.fix));
    });
    _sub = link.client.incoming.listen(
      _onIncomingMessage,
      onDone: () {
        _poller.stop();
        _client = null;
        final reason =
            link.refusal?.message ??
            _lastClientError?.message ??
            'Link closed by AImation.';
        _log.info('link: closed ($reason)');
        _emit(LinkDisconnected(reason));
      },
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
        final link = _client;
        if (link != null) {
          _poller.start(
            link: link,
            clock: _clock,
            expiresDays: _expiresDays,
            onStatus: _emit,
            onWarn: _log.warn,
          );
        }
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
        Ok(:final value) => _withClient(
          (link) => link.client.updateHello(value),
        ),
      };

  @override
  Future<Result<void>> sendSettings(pl.SettingsMessage settings) async {
    _lastSettings = settings;
    return _sendControl(settings);
  }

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
  void beginTake(String take) => _client?.beginTake(take);

  @override
  Future<Result<void>> sendFrame(EncodedFrame frame) async => _withClient((
    client,
  ) {
    final header = mapFrameHeader(frame);
    if (header.kind == pl.FrameKind.key || header.kind == pl.FrameKind.delta) {
      _poller.onVideoFrame();
    }
    return client.sendFrame(header, frame.bytes);
  });

  @override
  Future<Result<void>> disconnect() async {
    _connectGen++;
    _poller.stop();
    await _stateSub?.cancel();
    _stateSub = null;
    await _errorSub?.cancel();
    _errorSub = null;
    await _sub?.cancel();
    _sub = null;
    _lastClientError = null;
    _expiresDays = null;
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
    _disposed = true;
    _connectGen++;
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

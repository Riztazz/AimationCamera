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
import 'local_network_permission.dart';
import 'take_store_repository.dart';

export 'link_client_fake.dart';

const _closedErr = Err<void>(
  id: 'link.closed',
  message: 'Link is not connected.',
  fix: 'Pair with AImation first.',
);

/// Real TLS WebSocket link backed by `packages/phone_link`'s [pl.TakeLink].
///
/// Shares one persistent [TakeStoreRepository] with offline recording and
/// `TakesView`. Recorded frames persist in [pl.TakeStore] across drops and
/// drain once AImation welcomes the phone back.
final class LinkRepository implements LinkClient {
  /// Creates a link repository backed by a shared [takeStore] (or an owned
  /// store opened at [spoolDir] when [takeStore] is omitted).
  LinkRepository({
    TakeStoreRepository? takeStore,
    Directory? spoolDir,
    Future<Result<DeviceStatus>> Function()? readDeviceStatus,
    this._readHostTimeNs,
    pl.PhoneLog? log,
    Duration statusInterval = pl.statusEvery,
    this._wsPort,
    LocalNetworkPermission? localNetworkPermission,
  }) : _ownsStore = takeStore == null,
       _localNetworkPermission =
           localNetworkPermission ?? const AllowLocalNetworkPermission(),
       _takeStore =
           takeStore ??
           TakeStoreRepository.open(
             takesDir:
                 spoolDir ??
                 Directory(
                   '${Directory.systemTemp.path}${Platform.pathSeparator}phone_link_spool',
                 ),
           ),
       _clock = HostClock(),
       _poller = LinkStatusPoller(
         readDeviceStatus: readDeviceStatus,
         interval: statusInterval,
       ) {
    _log = log ?? pl.PhoneLog(clock: _clock);
    _takesChangeSub = _takeStore.changes.listen((_) {
      unawaited(sendTakesList());
    });
    _lowStorageSub = _takeStore.lowStorageStops.listen((_) {
      final active = _client != null ? _takes.take : null;
      stopLocalAndSave();
      if (active != null) {
        _emit(LinkStop(active));
      }
    });
  }

  /// Folder holding persisted take folders.
  Directory get spoolDir => _takeStore.rootDir;

  /// Shared persistent take store repository.
  TakeStoreRepository get takeStore => _takeStore;

  final bool _ownsStore;
  final LocalNetworkPermission _localNetworkPermission;
  final TakeStoreRepository _takeStore;
  final Future<Result<int>> Function()? _readHostTimeNs;
  final int? _wsPort;
  final HostClock _clock;
  late final pl.PhoneLog _log;
  final LinkStatusPoller _poller;
  final StreamController<LinkEvent> _events =
      StreamController<LinkEvent>.broadcast();
  final LinkEventCache _cache = LinkEventCache();
  pl.TakeRecorder _takes = pl.TakeRecorder();

  late final StreamSubscription<void> _takesChangeSub;
  late final StreamSubscription<String> _lowStorageSub;

  pl.TakeLink? _client;
  StreamSubscription<pl.ControlMessage>? _sub;
  StreamSubscription<pl.LinkConnectionState>? _stateSub;
  StreamSubscription<pl.Err<Object?>>? _errorSub;
  pl.Err<Object?>? _lastClientError;
  pl.SettingsMessage? _lastSettings;
  int? _expiresDays;
  String _pcName = 'DESKTOP';
  String? _pendingUploadTake;
  int _pendingUploadAckSeq = 0;
  String? _uploadingTake;
  bool _uploadAborted = false;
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
  bool get isConnected => _client != null;

  @override
  bool get isUploading =>
      _uploadingTake != null || (_client?.client.isUploading ?? false);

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
    _takes = pl.TakeRecorder();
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
    final permResult = await _localNetworkPermission.ensureGranted();
    if (_disposed || gen != _connectGen) return _closedErr;
    if (permResult case final Err<void> err) {
      _log.warn('link: permission denied (${err.id}): ${err.message}');
      return err;
    }
    await _poller.prime(onWarn: _log.warn);
    _takeStore.updateFreeStorageBytes(_poller.freeStorageBytes);
    if (_disposed || gen != _connectGen) return _closedErr;
    final parsedHello = (helloMsg as Ok<pl.HelloMessage>).value;
    final connResult = await pl.TakeLink.connect(
      target: (targetResult as Ok<pl.LinkTarget>).value,
      hello: parsedHello,
      takes: _takes,
      takeStore: _takeStore.store,
      deferRecord: true,
      clock: _clock,
      readFreeStorageBytes: () => _poller.freeStorageBytes,
      log: _log,
      onUploadStateChanged: _onUploadStateChanged,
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
    _pendingUploadTake = null;
    _pendingUploadAckSeq = 0;
    _uploadingTake = null;
    _uploadAborted = false;
    _wasReconnecting = false;
    _log.info('link: connected to $_pcName');
    _stateSub = link.client.connectionStates.listen(_onConnectionState);
    _errorSub = link.client.errors.listen((err) {
      _lastClientError = err;
      _log.warn('link: error (${err.id}): ${err.message}');
      if (_uploadingTake != null &&
          (!link.client.isUploading ||
              err.id.startsWith('link.spool.') ||
              err.id.startsWith('phone.upload.') ||
              err.id == 'link.media.stall' ||
              err.id == 'link.send')) {
        _finishActiveUpload(aborted: true);
      }
      _emit(LinkError(id: err.id, message: err.message, fix: err.fix));
    });
    _sub = link.client.incoming.listen(
      _onIncomingMessage,
      onDone: () {
        _poller.stop();
        _client = null;
        _finishActiveUpload(aborted: true);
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
        _finishActiveUpload(aborted: true);
        _log.warn('link: reconnecting to $_pcName');
      case pl.LinkConnectionState.connected:
        if (_wasReconnecting) {
          _wasReconnecting = false;
          _log.info('link: reconnected to $_pcName');
        }
      case pl.LinkConnectionState.closed:
        _wasReconnecting = false;
        _finishActiveUpload(aborted: true);
        _poller.stop();
    }
  }

  void _onUploadStateChanged(bool uploading) {
    if (uploading) {
      final take = _client?.client.activeUploadTake ?? _pendingUploadTake ?? '';
      final ackSeq = _client?.client.activeUploadAckSeq ?? _pendingUploadAckSeq;
      _uploadingTake = take;
      _uploadAborted = false;
      final manifest = _takeStore.manifestFor(take);
      _emit(
        LinkUploadStarted(
          take: take,
          ackSeq: ackSeq,
          totalSeq: manifest?.lastSeq ?? 0,
          totalBytes: manifest?.bytes ?? 0,
        ),
      );
      return;
    }
    if (_uploadAborted) {
      _finishActiveUpload(aborted: true);
    }
  }

  void _finishActiveUpload({required bool aborted}) {
    final active = _uploadingTake;
    if (active == null) return;
    _uploadingTake = null;
    _uploadAborted = false;
    _emit(LinkUploadEnded(take: active, completed: !aborted, aborted: aborted));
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
            onStatus: (status) {
              _takeStore.updateFreeStorageBytes(_poller.freeStorageBytes);
              _takeStore.store.checkStorage();
              _emit(status);
            },
            onWarn: _log.warn,
          );
        }
      case pl.UploadStartMessage(:final take, :final ackSeq):
        _pendingUploadTake = take;
        _pendingUploadAckSeq = ackSeq;
        _uploadAborted = false;
      case pl.UploadAbortMessage(:final take):
        if (_uploadingTake == take) {
          _uploadAborted = true;
          _finishActiveUpload(aborted: true);
        }
      case pl.AckMessage(:final stream, :final take, :final seq)
          when stream == pl.uploadMediaStream:
        final active = _uploadingTake;
        if (active != null && (take.isEmpty || take == active)) {
          final totalSeq = _takeStore.manifestFor(active)?.lastSeq ?? 0;
          _emit(
            LinkUploadProgress(take: active, ackSeq: seq, totalSeq: totalSeq),
          );
        }
      case pl.SavedMessage(:final take):
        if (_uploadingTake == take) {
          _finishActiveUpload(aborted: false);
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
  Future<Result<void>> sendSettings(
    pl.SettingsMessage settings, {
    int? replyTo,
  }) async {
    final outgoing = withSettingsReplyTo(settings, replyTo);
    _lastSettings = outgoing;
    return _sendControl(outgoing);
  }

  @override
  Future<Result<void>> sendCmdAck({
    required int? replyTo,
    required bool ok,
    String? id,
    String? message,
    String? fix,
  }) async => _sendControl(
    pl.CmdAckMessage(
      replyTo: replyTo,
      ok: ok,
      id: id,
      message: message,
      fix: fix,
    ),
  );

  @override
  Future<Result<void>> sendStopped({
    int? replyTo,
    required String take,
    required int lastSeq,
  }) async => _sendControl(
    pl.StoppedMessage(replyTo: replyTo, take: take, lastSeq: lastSeq),
  );

  @override
  Future<Result<void>> sendError({
    int? replyTo,
    required String id,
    required String message,
    required String fix,
  }) async => _sendControl(
    pl.ErrorMessage(replyTo: replyTo, id: id, message: message, fix: fix),
  );

  @override
  Future<Result<void>> sendGyro(List<pl.GyroSample> samples) async =>
      _sendControl(pl.GyroMessage(samples: samples));

  @override
  Future<Result<void>> sendTrigger(
    pl.TriggerAction action,
    pl.TriggerSource source,
  ) async => _sendControl(pl.TriggerMessage(action: action, source: source));

  @override
  Future<Result<void>> sendTakesList() async =>
      _withClient((link) => link.client.sendTakesList());

  @override
  Future<Result<void>> sendUploadRequest(String take) async =>
      _withClient((link) => link.client.requestUpload(take));

  @override
  Future<Result<void>> sendUploadAbort(String take) async {
    if (_uploadingTake != null && _uploadingTake != take) {
      return const Ok<void>(null);
    }
    if (_uploadingTake == take) {
      _uploadAborted = true;
    }
    final abortedTake = _client?.abortLocalUpload();
    if (abortedTake == null && _uploadingTake == take) {
      _finishActiveUpload(aborted: true);
    }
    return _sendControl(
      pl.ErrorMessage(
        replyTo: null,
        id: 'phone.upload.aborted',
        message: 'Upload of $take cancelled on phone.',
        fix: 'Restart upload from AImation or Saved Takes.',
      ),
    );
  }

  @override
  void stopLocalAndSave() {
    _client?.stopLocalAndSave();
  }

  @override
  void logInfo(String line) => _log.info(line);

  @override
  void logWarn(String line) => _log.warn(line);

  @override
  void beginTake(String take, {pl.SettingsMessage? settings}) =>
      _client?.beginTake(take, settings: settings ?? _lastSettings);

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
    _pendingUploadTake = null;
    _uploadingTake = null;
    _uploadAborted = false;
    _takes = pl.TakeRecorder();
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

  /// Closes the event stream, underlying link, and owned take store if any.
  Future<void> dispose() async {
    _disposed = true;
    _connectGen++;
    unawaited(_takesChangeSub.cancel());
    unawaited(_lowStorageSub.cancel());
    await disconnect();
    if (_ownsStore) {
      _takeStore.close();
    }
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

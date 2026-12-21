import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'clock.dart';
import 'command_fifo.dart';
import 'frame_header.dart';
import 'link_config.dart';
import 'link_reconnector.dart';
import 'link_sockets.dart';
import 'link_target.dart';
import 'live_preview_ring.dart';
import 'media_outbox.dart';
import 'messages.dart';
import 'phone_log.dart';
import 'protocol.dart';
import 'result.dart';
import 'status_meter.dart';
import 'take_store.dart';
import 'upload_engine.dart';

part 'link_session.dart';

/// Dual-socket TLS WebSocket client for Protocol v2 `/control` and `/media`.
///
/// Manages per-attempt 128-bit `session` IDs, bidirectional liveness (2 s WS
/// ping, continuous 1 Hz `status`, 6 s RX silence teardown), async `/media`
/// writing with a 3 s stall timeout, bounded 4-frame [LivePreviewRing], serial
/// [CommandFifo] with `cmdId`/`replyTo` correlation, persistent [TakeStore]
/// integration, and resumable `stream=1` uploads.
final class PhoneLinkClient {
  HelloMessage _hello;
  final Clock _clock;
  final TakeStore? _ownedStore;
  final MediaOutbox _outbox;
  final ReconnectConfig? _reconnect;
  final LivenessConfig _liveness;
  final LinkReconnector _reconnector;
  final PhoneLog? _log;
  final StatusMeter _statusMeter;
  final Duration _closeTimeout;
  final StatefulCommandHandler? _onCommand;
  final bool _autoStartStoreOnRecord;
  final void Function(String take)? _onLowStorageStop;
  final AsyncMediaBatchWriter? _mediaWriterOverride;
  final CommandFifo _commandFifo = CommandFifo();
  final StreamController<ControlMessage> _incoming =
      StreamController<ControlMessage>.broadcast();
  final StreamController<Err<Object?>> _errors =
      StreamController<Err<Object?>>.broadcast();
  final StreamController<LinkConnectionState> _states =
      StreamController<LinkConnectionState>.broadcast();
  final Completer<void> _done = Completer<void>();
  final List<ErrorMessage> _pendingStoreErrors = <ErrorMessage>[];

  UploadEngine? _uploadEngine;
  LinkSockets? _sockets;
  String _sessionId;
  Completer<void> _controlEnded = Completer<void>();
  Completer<void> _mediaEnded = Completer<void>();
  Future<void>? _drainFuture;
  Future<void>? _mediaPumpFuture;
  Future<void> _mediaWriteTail = Future<void>.value();
  bool _mediaPumpRunning = false;
  int _generation = 0;
  LinkConnectionState _state = LinkConnectionState.connected;
  Timer? _statusTimer;
  Timer? _rxSilenceTimer;
  bool _closed = false;
  bool _welcomed = false;
  bool _attemptWelcomed = false;
  ErrorMessage? _refusal;
  Future<void>? _closeFuture;

  PhoneLinkClient._({
    required LinkTarget target,
    required this._hello,
    required LinkSockets sockets,
    required Clock clock,
    required TakeStore? store,
    required this._ownedStore,
    required int drainBudgetBytes,
    required int livePreviewCapacity,
    required this._reconnect,
    required this._liveness,
    required this._log,
    required this._closeTimeout,
    required this._onCommand,
    required this._autoStartStoreOnRecord,
    required this._onLowStorageStop,
    required this._mediaWriterOverride,
    SettingsMessage? Function()? fallbackUploadSettings,
    void Function(bool uploading)? onUploadStateChanged,
  }) : _clock = clock,
       _sessionId = sockets.sessionId,
       _outbox = MediaOutbox(
         store: store,
         drainBudgetBytes: drainBudgetBytes,
         livePreviewCapacity: livePreviewCapacity,
       ),
       _reconnector = LinkReconnector(
         target,
         pingInterval: _liveness.pingInterval,
       ),
       _statusMeter = StatusMeter(clock) {
    if (store != null) {
      _uploadEngine = UploadEngine(
        store: store,
        currentHello: () => _hello,
        fallbackSettings: fallbackUploadSettings,
        sendControl: sendControl,
        writeBatch: _writeUploadBatch,
        onUploadingChanged: (uploading) {
          onUploadStateChanged?.call(uploading);
          if (!uploading) {
            _scheduleMediaPump(_generation);
          }
        },
        onError: _emitError,
      );
    }
    _attachSockets(sockets, _generation);
  }

  /// Connects `/control?key=<k>&session=<sid>` and `/media?key=<k>&session=<sid>` to [target].
  ///
  /// When [storeDir] is given without [takeStore], the client opens and owns a
  /// persistent [TakeStore] (flushing handles on [close] without deleting
  /// unsaved takes). A caller-supplied [takeStore] stays owned by the caller.
  static Future<Result<PhoneLinkClient>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    Clock? clock,
    TakeStore? takeStore,
    Directory? storeDir,
    TakeStorePolicy storePolicy = const TakeStorePolicy(),
    int livePreviewCapacity = defaultLivePreviewCapacity,
    int? Function()? readFreeStorageBytes,
    ReconnectConfig? reconnect,
    LivenessConfig liveness = const LivenessConfig(),
    PhoneLog? log,
    StatusInputs Function()? statusInputs,
    Duration statusInterval = statusEvery,
    Duration closeTimeout = defaultCloseTimeout,
    StatefulCommandHandler? onCommand,
    bool autoStartStoreOnRecord = true,
    SettingsMessage? Function()? fallbackUploadSettings,
    void Function(bool uploading)? onUploadStateChanged,
    void Function(String take)? onLowStorageStop,
    AsyncMediaBatchWriter? mediaWriterOverride,
  }) async {
    final sessionId = generateSessionId();
    final opened = await openPinnedSockets(
      target,
      sessionId: sessionId,
      pingInterval: liveness.pingInterval,
    );
    if (opened case final Err<LinkSockets> err) return err.retype();
    final sockets = (opened as Ok<LinkSockets>).value;
    final freeBytesReader =
        readFreeStorageBytes ??
        (statusInputs == null
            ? null
            : () => statusInputs().freeStorageMb * 1024 * 1024);

    PhoneLinkClient? clientRef;
    final ownedStore = takeStore == null && storeDir != null
        ? TakeStore.open(
            storeDir,
            policy: storePolicy,
            readFreeStorageBytes: freeBytesReader,
            onLowStorageStop: (take) => clientRef?._handleLowStorageStop(take),
            onTakesChanged: () => clientRef?.sendTakesList(),
          )
        : null;
    final activeStore = takeStore ?? ownedStore;
    final client = PhoneLinkClient._(
      target: target,
      hello: hello,
      sockets: sockets,
      clock: clock ?? StopwatchClock(),
      store: activeStore,
      ownedStore: ownedStore,
      drainBudgetBytes:
          activeStore?.policy.drainBudgetBytes ?? storePolicy.drainBudgetBytes,
      livePreviewCapacity: livePreviewCapacity,
      reconnect: reconnect,
      liveness: liveness,
      log: log,
      closeTimeout: closeTimeout,
      onCommand: onCommand,
      autoStartStoreOnRecord: autoStartStoreOnRecord,
      onLowStorageStop: onLowStorageStop,
      mediaWriterOverride: mediaWriterOverride,
      fallbackUploadSettings: fallbackUploadSettings,
      onUploadStateChanged: onUploadStateChanged,
    );
    clientRef = client;
    if (client.sendControl(hello) case final Err<void> err) {
      await client.close();
      return err.retype();
    }
    if (statusInputs != null) {
      client.startStatus(statusInputs, interval: statusInterval);
    }
    return Ok(client);
  }

  /// Broadcast stream of parsed incoming [ControlMessage]s from AImation.
  Stream<ControlMessage> get incoming => _incoming.stream;

  /// Broadcast stream of non-fatal link or protocol errors surfaced on this connection.
  Stream<Err<Object?>> get errors => _errors.stream;

  /// Broadcast stream of connection state transitions.
  Stream<LinkConnectionState> get connectionStates => _states.stream;

  /// Current connection state.
  LinkConnectionState get connectionState => _state;

  /// Active 32-hex session ID of the current connection attempt.
  String get sessionId => _sessionId;

  /// Attached [TakeStore], if any.
  TakeStore? get takeStore => _outbox.store;

  /// Whether a `stream=1` offline take upload is currently active.
  bool get isUploading => _uploadEngine?.isUploading ?? false;

  /// Take ID currently uploading on `stream=1`, or null.
  String? get activeUploadTake => _uploadEngine?.activeTake;

  /// Highest acknowledged sequence number for the active `stream=1` upload.
  int get activeUploadAckSeq => _uploadEngine?.ackedSeq ?? 0;

  /// Completes when the link permanently closes.
  Future<void> get done => _done.future;

  /// The error the PC sent in answer to this connection attempt's hello before welcoming it.
  ErrorMessage? get refusal => _refusal;

  /// Whether this link is permanently closed.
  bool get isClosed => _closed;

  /// Whether the current connection attempt has received a `welcome` from AImation.
  bool get isWelcomed => _attemptWelcomed;

  /// Whether this link is currently offline or draining stored frames after a drop.
  bool get isReconnecting => _state == LinkConnectionState.reconnecting;

  /// Current unacknowledged live spool span in seconds (`0.0` when empty or unspooled).
  double get spoolSeconds => _outbox.store?.spoolSeconds ?? 0.0;

  /// Total camera frames dropped, counted from `frameIndex` gaps.
  int get droppedFrames => _statusMeter.dropped;

  /// Total preview frames dropped by the bounded 4-frame [LivePreviewRing].
  int get droppedPreviewFrames => _outbox.droppedPreviewCount;

  /// Builds a [StatusMessage] from [inputs], measured socket Mbit/s, [spoolSeconds], and [droppedFrames].
  StatusMessage buildStatus(StatusInputs inputs) =>
      _statusMeter.build(inputs, spoolS: spoolSeconds);

  /// Replaces the `hello` sent on future reconnects and transmits [hello] now.
  Result<void> updateHello(HelloMessage hello) {
    _hello = hello;
    return sendControl(hello);
  }

  /// Sends one [ControlMessage] as exact compact JSON text on `/control`.
  Result<void> sendControl(ControlMessage message) {
    final sockets = _sockets;
    if (_closed || sockets == null) {
      return Err(
        id: _closed ? 'link.closed' : 'link.reconnecting',
        message: _closed
            ? 'Cannot send a control message on a closed link.'
            : 'Cannot send a control message while reconnecting.',
        fix: 'Wait for reconnect or reconnect to AImation.',
      );
    }
    try {
      sockets.control.add(message.toJsonString());
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send control message: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  /// Sends the current [TakeStore.buildTakesList] on `/control` when connected and welcomed.
  Result<void> sendTakesList() {
    final store = _outbox.store;
    if (store == null || _closed || _sockets == null || !_attemptWelcomed) {
      return const Ok(null);
    }
    return sendControl(store.buildTakesList());
  }

  /// Requests that the PC initiate upload of locally stored [take] (`uploadRequest`).
  Result<void> requestUpload(String take) =>
      sendControl(UploadRequestMessage(take: take));

  /// Aborts any active `stream=1` upload locally, stopping the upload pump and
  /// resuming live preview frames immediately. Returns the aborted take ID, or null.
  String? abortLocalUpload() {
    final engine = _uploadEngine;
    if (engine == null || !engine.isUploading) return null;
    final take = engine.activeTake;
    engine.cancel();
    return take;
  }

  /// Sends one binary media message on `/media`.
  ///
  /// Recorded frames persist into [TakeStore]; unrecorded preview frames use
  /// the bounded 4-frame [LivePreviewRing]. An async writer flushes packets
  /// with a 3 s stall timeout (`#7858`).
  Result<void> sendMediaFrame(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a media frame on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    _statusMeter.onMediaFrame(header);
    final isRecorded = (header.flags & FrameFlag.recorded) != 0;
    if (isUploading && !isRecorded) {
      return const Ok(null);
    }
    _outbox.enqueue(
      header,
      payload,
      connected: _sockets != null,
      onStoreError: _onStoreError,
    );
    _scheduleMediaPump(_generation);
    return const Ok(null);
  }

  /// Starts sending periodic `status` messages once per [interval] continuously,
  /// including during spool drain and `stream=1` upload, and runs 1 Hz storage checks.
  void startStatus(
    StatusInputs Function() readInputs, {
    Duration interval = statusEvery,
  }) {
    _statusMeter.resetWindow();
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(interval, (_) {
      if (_closed) return;
      _outbox.store?.checkStorage();
      if (_sockets == null || !_attemptWelcomed) return;
      if (sendControl(buildStatus(readInputs())) case final Err<void> err) {
        _emitError(err.retype());
      }
    });
  }

  /// Closes both sockets now, stays offline for [duration] while recording into the store, and reconnects.
  Future<void> dropFor(Duration duration) async {
    if (_closed) return;
    _beginReconnect(
      _reconnect ?? const ReconnectConfig(),
      initialPause: duration,
    );
  }

  /// Closes `/media` then `/control` within the close deadline and flushes persistent [TakeStore] handles.
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    _cancelRxSilenceTimer();
    _reconnector.cancel();
    _commandFifo.reset();
    _uploadEngine?.cancel();
    _log?.detach();
    _setState(LinkConnectionState.closed);
    if (!_done.isCompleted) _done.complete();
    _closeFuture = _doClose();
    return _closeFuture!;
  }
}

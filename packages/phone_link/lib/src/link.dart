import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'clock.dart';
import 'frame_header.dart';
import 'link_config.dart';
import 'link_reconnector.dart';
import 'link_sockets.dart';
import 'link_target.dart';
import 'media_outbox.dart';
import 'messages.dart';
import 'phone_log.dart';
import 'protocol.dart';
import 'result.dart';
import 'spool.dart';
import 'status_meter.dart';

part 'link_session.dart';

/// Dual-socket TLS WebSocket client for `/control` and `/media` with spool, reconnect, status, and log forwarding.
final class PhoneLinkClient {
  HelloMessage _hello;
  final Clock _clock;
  final MediaSpool? _ownedSpool;
  final MediaOutbox _outbox;
  final ReconnectConfig? _reconnect;
  final LinkReconnector _reconnector;
  final PhoneLog? _log;
  final StatusMeter _statusMeter;
  final Duration _closeTimeout;
  final StreamController<ControlMessage> _incoming =
      StreamController<ControlMessage>.broadcast();
  final StreamController<Err<Object?>> _errors =
      StreamController<Err<Object?>>.broadcast();
  final StreamController<LinkConnectionState> _states =
      StreamController<LinkConnectionState>.broadcast();
  final Completer<void> _done = Completer<void>();
  final List<ErrorMessage> _pendingSpoolErrors = <ErrorMessage>[];

  LinkSockets? _sockets;
  Completer<void> _controlEnded = Completer<void>();
  Completer<void> _mediaEnded = Completer<void>();
  Future<void>? _drainFuture;
  int _generation = 0;
  LinkConnectionState _state = LinkConnectionState.connected;
  Timer? _statusTimer;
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
    required MediaSpool? spool,
    required this._ownedSpool,
    required int drainBudgetBytes,
    required this._reconnect,
    required this._log,
    required this._closeTimeout,
  }) : _clock = clock,
       _outbox = MediaOutbox(spool: spool, drainBudgetBytes: drainBudgetBytes),
       _reconnector = LinkReconnector(target),
       _statusMeter = StatusMeter(clock) {
    _attachSockets(sockets, _generation);
  }

  /// Connects `/control` and `/media` to [target] with SHA-256 certificate pinning.
  ///
  /// When [spoolDir] is given without [spool], the client builds and owns the
  /// spool, purging stale `.spool` files on connect and deleting unsaved files
  /// on [close]. A caller-supplied [spool] stays owned by the caller.
  static Future<Result<PhoneLinkClient>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    Clock? clock,
    MediaSpool? spool,
    Directory? spoolDir,
    SpoolPolicy spoolPolicy = const SpoolPolicy(),
    int? Function()? readFreeStorageBytes,
    ReconnectConfig? reconnect,
    PhoneLog? log,
    StatusInputs Function()? statusInputs,
    Duration statusInterval = statusEvery,
    Duration closeTimeout = defaultCloseTimeout,
  }) async {
    final opened = await openPinnedSockets(target);
    if (opened case final Err<LinkSockets> err) return err.retype();
    final sockets = (opened as Ok<LinkSockets>).value;
    final freeBytesReader =
        readFreeStorageBytes ??
        (statusInputs == null
            ? null
            : () => statusInputs().freeStorageMb * 1024 * 1024);
    final ownedSpool = spool == null && spoolDir != null
        ? MediaSpool(
            spoolDir,
            policy: spoolPolicy,
            readFreeStorageBytes: freeBytesReader,
          )
        : null;
    ownedSpool?.purgeStaleFiles();
    final activeSpool = spool ?? ownedSpool;
    final client = PhoneLinkClient._(
      target: target,
      hello: hello,
      sockets: sockets,
      clock: clock ?? StopwatchClock(),
      spool: activeSpool,
      ownedSpool: ownedSpool,
      drainBudgetBytes:
          activeSpool?.policy.drainBudgetBytes ?? spoolPolicy.drainBudgetBytes,
      reconnect: reconnect,
      log: log,
      closeTimeout: closeTimeout,
    );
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

  /// Completes when the link permanently closes.
  Future<void> get done => _done.future;

  /// The error the PC sent in answer to this connection attempt's hello,
  /// before welcoming it: the browser page holds the camera, another phone is
  /// linked, or the protocol differs. A refused attempt closes the link.
  ErrorMessage? get refusal => _refusal;

  /// Whether this link is permanently closed.
  bool get isClosed => _closed;

  /// Whether the current connection attempt has received a `welcome` from AImation.
  bool get isWelcomed => _attemptWelcomed;

  /// Whether this link is currently offline or draining spooled frames after a drop.
  bool get isReconnecting => _state == LinkConnectionState.reconnecting;

  /// Current unacknowledged spool span in seconds (`0.0` when empty or unspooled).
  double get spoolSeconds => _outbox.spool?.spoolSeconds ?? 0.0;

  /// Total camera frames dropped, counted from `frameIndex` gaps.
  int get droppedFrames => _statusMeter.dropped;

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

  /// Sends one binary media message on `/media`, spooling recorded frames and queuing live frames behind spool drain.
  Result<void> sendMediaFrame(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a media frame on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    _statusMeter.onMediaFrame(header);
    final sent = _outbox.send(
      header,
      payload,
      connected: _sockets != null,
      writeSocket: _writeMediaPacket,
      onSpoolError: _onSpoolError,
    );
    if (sent case Err<void>()
        when _reconnect != null && _sockets != null && _welcomed) {
      _beginReconnect(_reconnect);
      return const Ok(null);
    }
    return sent;
  }

  /// Starts sending periodic `status` messages once per [interval] using app-injected [readInputs].
  void startStatus(
    StatusInputs Function() readInputs, {
    Duration interval = statusEvery,
  }) {
    _statusMeter.resetWindow();
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(interval, (_) {
      if (_closed ||
          _sockets == null ||
          !_attemptWelcomed ||
          _outbox.isBuffering) {
        return;
      }
      if (sendControl(buildStatus(readInputs())) case final Err<void> err) {
        _emitError(err.retype());
      }
    });
  }

  /// Closes both sockets now, stays offline for [duration] while recording into the spool, and reconnects.
  Future<void> dropFor(Duration duration) async {
    if (_closed) return;
    _beginReconnect(
      _reconnect ?? const ReconnectConfig(),
      initialPause: duration,
    );
  }

  /// Closes `/media` then `/control` within the close deadline, deletes unsaved spool files, and frees resources.
  Future<void> close() {
    if (_closeFuture != null) return _closeFuture!;
    _closed = true;
    _generation++;
    _statusTimer?.cancel();
    _statusTimer = null;
    _reconnector.cancel();
    _log?.detach();
    _setState(LinkConnectionState.closed);
    if (!_done.isCompleted) _done.complete();
    _closeFuture = _doClose();
    return _closeFuture!;
  }
}

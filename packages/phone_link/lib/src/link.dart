import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'clock.dart';
import 'frame_header.dart';
import 'messages.dart';
import 'protocol.dart';
import 'result.dart';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Parsed QR pairing target for the native phone link.
final class LinkTarget {
  final String host;
  final String key;
  final String fingerprintHex;
  final int version;
  final int wsPort;

  const LinkTarget({
    required this.host,
    required this.key,
    required this.fingerprintHex,
    required this.version,
    this.wsPort = nativeLinkPort,
  });

  /// Control WebSocket URI (`wss://<host>:<wsPort>/control?key=<key>`).
  Uri get controlUri => Uri(
    scheme: 'wss',
    host: host,
    port: wsPort,
    path: '/control',
    queryParameters: <String, String>{'key': key},
  );

  /// Media WebSocket URI (`wss://<host>:<wsPort>/media?key=<key>`).
  Uri get mediaUri => Uri(
    scheme: 'wss',
    host: host,
    port: wsPort,
    path: '/media',
    queryParameters: <String, String>{'key': key},
  );
}

/// Parses a pairing QR URL (`https://<ip>:47613/?key=<k>&fp=<64hex>&v=1`).
Result<LinkTarget> parseLinkAddress(
  String qrUrl, {
  int wsPort = nativeLinkPort,
}) {
  final Uri uri;
  try {
    uri = Uri.parse(qrUrl);
  } on FormatException {
    return const Err(
      id: 'link.url',
      message: 'Pairing address is not a valid URL.',
      fix: 'Scan the QR code in AImation again.',
    );
  }
  if (uri.scheme != 'https' || uri.host.isEmpty) {
    return const Err(
      id: 'link.url',
      message: 'Pairing address must use https with a host.',
      fix: 'Scan the QR code in AImation again.',
    );
  }
  final key = uri.queryParameters['key'] ?? '';
  if (key.isEmpty) {
    return const Err(
      id: 'link.url',
      message: 'Pairing address is missing its key.',
      fix: 'Scan the QR code in AImation again.',
    );
  }
  final fp = uri.queryParameters['fp'] ?? '';
  if (!_hex64.hasMatch(fp)) {
    return const Err(
      id: 'link.url',
      message: 'Pairing address certificate fingerprint is not 64 lowercase hex characters.',
      fix: 'Scan the QR code in AImation again.',
    );
  }
  final v = int.tryParse(uri.queryParameters['v'] ?? '');
  if (v != linkProtocol) {
    return Err(
      id: 'link.url',
      message:
          'Pairing address version is ${uri.queryParameters['v']}; expected $linkProtocol.',
      fix: 'Update AImation or AimationCamera so both use the same pairing version.',
    );
  }
  return Ok(
    LinkTarget(
      host: uri.host,
      key: key,
      fingerprintHex: fp,
      version: v!,
      wsPort: wsPort,
    ),
  );
}

/// Dual-socket TLS WebSocket client for `/control` and `/media`.
final class PhoneLinkClient {
  final HttpClient _httpClient;
  final WebSocket _controlSocket;
  final WebSocket _mediaSocket;
  final Clock _clock;
  final StreamController<ControlMessage> _incoming =
      StreamController<ControlMessage>.broadcast();
  final StreamController<Err<Object?>> _errors =
      StreamController<Err<Object?>>.broadcast();
  final Completer<void> _done = Completer<void>();
  late final StreamSubscription<Object?> _controlSub;
  late final StreamSubscription<Object?> _mediaSub;
  Timer? _statusTimer;
  bool _closed = false;
  Future<void>? _closeFuture;

  PhoneLinkClient._(
    this._httpClient,
    this._controlSocket,
    this._mediaSocket,
    this._clock,
  ) {
    _controlSub = _controlSocket.listen(
      _onControlData,
      onDone: _onSocketClosed,
      onError: (_) => _onSocketClosed(),
    );
    _mediaSub = _mediaSocket.listen(
      (_) {},
      onDone: _onSocketClosed,
      onError: (_) => _onSocketClosed(),
    );
  }

  /// Connects `/control` and `/media` to [target] with no trusted system roots so every cert goes through SHA-256 pinning.
  static Future<Result<PhoneLinkClient>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    Clock? clock,
  }) async {
    final effectiveClock = clock ?? StopwatchClock();
    var certRejected = false;
    final context = SecurityContext(withTrustedRoots: false);
    final httpClient = HttpClient(context: context)
      ..badCertificateCallback = (X509Certificate cert, String host, int port) {
        final digest = sha256.convert(cert.der).toString();
        if (digest == target.fingerprintHex) {
          return true;
        }
        certRejected = true;
        return false;
      };

    WebSocket? control;
    WebSocket? media;
    try {
      control = await WebSocket.connect(
        target.controlUri.toString(),
        customClient: httpClient,
      );
      media = await WebSocket.connect(
        target.mediaUri.toString(),
        customClient: httpClient,
      );
    } on Object catch (error) {
      await control?.close();
      await media?.close();
      httpClient.close(force: true);
      if (certRejected) {
        return const Err(
          id: 'link.certificate',
          message: 'Server TLS certificate fingerprint did not match the paired QR fingerprint.',
          fix: 'Scan the current QR code in AImation again.',
        );
      }
      return Err(
        id: 'link.connect',
        message:
            'Could not connect to AImation at ${target.host}:${target.wsPort}: $error',
        fix: 'Check that AImation is open on the same network and listening for a phone.',
      );
    }

    final client = PhoneLinkClient._(
      httpClient,
      control,
      media,
      effectiveClock,
    );
    final sendRes = client.sendControl(hello);
    if (sendRes case Err(:final id, :final message, :final fix)) {
      await client.close();
      return Err(id: id, message: message, fix: fix);
    }
    return Ok(client);
  }

  /// Broadcast stream of parsed incoming [ControlMessage]s from AImation.
  Stream<ControlMessage> get incoming => _incoming.stream;

  /// Broadcast stream of non-fatal link or protocol errors surfaced on this connection.
  Stream<Err<Object?>> get errors => _errors.stream;

  /// Completes when either socket closes or [close] is called.
  Future<void> get done => _done.future;

  /// Whether this link has been closed locally or by the remote peer.
  bool get isClosed => _closed;

  /// Sends one [ControlMessage] as exact compact JSON text on `/control`.
  Result<void> sendControl(ControlMessage message) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a control message on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    try {
      _controlSocket.add(message.toJsonString());
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send control message: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  /// Sends one binary media message (`96-byte header + payload`) on `/media`.
  Result<void> sendMediaFrame(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a media frame on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    final packet = Uint8List(frameHeaderBytes + payload.length);
    packet.setRange(0, frameHeaderBytes, header.encode());
    if (payload.isNotEmpty) {
      packet.setRange(frameHeaderBytes, packet.length, payload);
    }
    try {
      _mediaSocket.add(packet);
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send media frame: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  /// Starts sending periodic `status` messages once per [interval].
  void startStatusTimer(
    StatusMessage Function() buildStatus, {
    Duration interval = statusEvery,
  }) {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(interval, (_) {
      if (_closed) {
        return;
      }
      if (sendControl(buildStatus()) case Err(
        :final id,
        :final message,
        :final fix,
      )) {
        _emitError(Err<Object?>(id: id, message: message, fix: fix));
      }
    });
  }

  /// Closes both WebSockets, stops timers, and releases the underlying [HttpClient].
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    _closed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    if (!_done.isCompleted) {
      _done.complete();
    }
    _closeFuture = _doClose();
    return _closeFuture!;
  }

  Future<void> _doClose() async {
    try {
      await _controlSocket.close().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {},
      );
      await _mediaSocket.close().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {},
      );
      await _controlSub.cancel().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {},
      );
      await _mediaSub.cancel().timeout(
        const Duration(milliseconds: 300),
        onTimeout: () {},
      );
    } finally {
      _httpClient.close(force: true);
      if (!_incoming.isClosed) {
        await _incoming.close();
      }
      if (!_errors.isClosed) {
        await _errors.close();
      }
    }
  }

  void _onSocketClosed() {
    unawaited(close());
  }

  void _emitError(Err<Object?> err) {
    if (!_errors.isClosed) {
      _errors.add(err);
    }
  }

  void _onControlData(Object? raw) {
    final t1 = _clock.nowNs();
    if (raw is! String) {
      const err = Err<Object?>(
        id: 'phone.message.json',
        message: 'Control socket received a non-text frame.',
        fix: 'Send compact UTF-8 JSON text messages on /control.',
      );
      _emitError(err);
      sendControl(ErrorMessage(id: err.id, message: err.message, fix: err.fix));
      return;
    }
    switch (ControlMessage.parse(raw)) {
      case Ok(:final value):
        if (value is SyncMessage) {
          final reply = SyncedMessage(
            t0Ns: value.t0Ns,
            t1Ns: t1,
            t2Ns: _clock.nowNs(),
          );
          if (sendControl(reply) case Err(
            :final id,
            :final message,
            :final fix,
          )) {
            _emitError(Err<Object?>(id: id, message: message, fix: fix));
          }
        }
        if (!_incoming.isClosed) {
          _incoming.add(value);
        }
      case Err(:final id, :final message, :final fix):
        _emitError(Err<Object?>(id: id, message: message, fix: fix));
        sendControl(ErrorMessage(id: id, message: message, fix: fix));
    }
  }
}

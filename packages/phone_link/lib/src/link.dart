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
  /// PC IPv4 or hostname.
  final String host;

  /// One-session link key from the QR query parameter `key`.
  final String key;

  /// Expected lowercase 64-char SHA-256 hex digest of the server's DER certificate.
  final String fingerprintHex;

  /// QR link version (`1`).
  final int version;

  /// Native WebSocket port (`47614` by default).
  final int wsPort;

  /// Creates a parsed link target.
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
  late final StreamSubscription<Object?> _controlSub;
  Timer? _statusTimer;
  bool _closed = false;

  PhoneLinkClient._(
    this._httpClient,
    this._controlSocket,
    this._mediaSocket,
    this._clock,
  ) {
    _controlSub = _controlSocket.listen(
      _onControlData,
      onDone: () {
        if (!_incoming.isClosed) {
          unawaited(_incoming.close());
        }
      },
      onError: (_) {
        if (!_incoming.isClosed) {
          unawaited(_incoming.close());
        }
      },
    );
  }

  /// Connects `/control` and `/media` to [target], enforcing certificate SHA-256 pinning, and sends [hello].
  static Future<Result<PhoneLinkClient>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    Clock? clock,
  }) async {
    final effectiveClock = clock ?? StopwatchClock();
    var certRejected = false;
    final httpClient = HttpClient()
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

  /// Sends one [ControlMessage] as exact compact JSON text on `/control`.
  Result<void> sendControl(ControlMessage message) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a control message on a closed link.',
        fix: 'Reconnect to AImation before sending messages.',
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
        fix: 'Reconnect to AImation before sending frames.',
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
      if (!_closed) {
        sendControl(buildStatus());
      }
    });
  }

  /// Closes both WebSockets, stops timers, and releases the underlying [HttpClient].
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    await _controlSub.cancel();
    await _controlSocket.close();
    await _mediaSocket.close();
    _httpClient.close(force: true);
    if (!_incoming.isClosed) {
      await _incoming.close();
    }
  }

  void _onControlData(Object? raw) {
    final t1 = _clock.nowNs();
    if (raw is! String) {
      return;
    }
    final parsed = ControlMessage.parse(raw);
    if (parsed case Ok(:final value)) {
      if (value is SyncMessage) {
        sendControl(
          SyncedMessage(t0Ns: value.t0Ns, t1Ns: t1, t2Ns: _clock.nowNs()),
        );
      }
      if (!_incoming.isClosed) {
        _incoming.add(value);
      }
    }
  }
}

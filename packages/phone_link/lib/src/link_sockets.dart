import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'link_target.dart';
import 'result.dart';

const String _wsGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// The two open TLS WebSockets of one link, their underlying raw sockets, and their [HttpClient].
typedef LinkSockets = ({
  HttpClient httpClient,
  WebSocket control,
  WebSocket media,
  Socket rawControl,
  Socket rawMedia,
});

/// Opens `/control` then `/media` to [target], trusting only the certificate whose SHA-256 of DER equals the QR fingerprint.
///
/// The [HttpClient] carries no system roots, so every certificate reaches the
/// pin check. Each upgraded socket is detached so [closeSocketsBounded] and
/// [destroySockets] can hard-destroy a stalled connection without waiting for
/// the OS TCP timeout.
Future<Result<LinkSockets>> openPinnedSockets(LinkTarget target) async {
  var certRejected = false;
  final httpClient =
      HttpClient(context: SecurityContext(withTrustedRoots: false))
        ..badCertificateCallback =
            (X509Certificate cert, String host, int port) {
              if (sha256.convert(cert.der).toString() ==
                  target.fingerprintHex) {
                return true;
              }
              certRejected = true;
              return false;
            };

  ({WebSocket ws, Socket raw})? control;
  ({WebSocket ws, Socket raw})? media;
  try {
    control = await _upgradeSocket(httpClient, target.controlUri);
    media = await _upgradeSocket(httpClient, target.mediaUri);
  } on Object catch (error) {
    control?.raw.destroy();
    media?.raw.destroy();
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
  return Ok((
    httpClient: httpClient,
    control: control.ws,
    media: media.ws,
    rawControl: control.raw,
    rawMedia: media.raw,
  ));
}

/// Closes `/media` first and then `/control` within [timeout], then hard-destroys stalled sockets.
///
/// On a healthy link every frame queued before the call flushes and the PC
/// answers both closes before this future completes. When the PC stops reading
/// or vanishes without closing, the deadline fires and tears down the raw TCP
/// sockets so shutdown never blocks on OS timeouts.
Future<void> closeSocketsBounded(
  LinkSockets sockets, {
  required Future<void> mediaEnded,
  required Future<void> controlEnded,
  required Duration timeout,
  required void Function(Err<Object?>) onError,
  Future<void>? pendingWrite,
}) async {
  final deadline = Completer<void>();
  final timer = Timer(timeout, () {
    destroySockets(sockets);
    if (!deadline.isCompleted) {
      deadline.complete();
    }
  });
  final graceful = _gracefulClose(
    sockets,
    mediaEnded: mediaEnded,
    controlEnded: controlEnded,
    onError: onError,
    isTimedOut: () => deadline.isCompleted,
    pendingWrite: pendingWrite,
  );
  await Future.any<void>(<Future<void>>[graceful, deadline.future]);
  timer.cancel();
  if (deadline.isCompleted) {
    destroySockets(sockets);
    unawaited(graceful.catchError((Object _) {}));
  } else {
    sockets.httpClient.close(force: true);
  }
}

/// Immediately tears down both underlying sockets and their [HttpClient].
void destroySockets(LinkSockets sockets) {
  try {
    sockets.rawMedia.destroy();
  } on Object {
    // Best-effort teardown.
  }
  try {
    sockets.rawControl.destroy();
  } on Object {
    // Best-effort teardown.
  }
  sockets.httpClient.close(force: true);
}

Future<void> _gracefulClose(
  LinkSockets sockets, {
  required Future<void> mediaEnded,
  required Future<void> controlEnded,
  required void Function(Err<Object?>) onError,
  required bool Function() isTimedOut,
  Future<void>? pendingWrite,
}) async {
  if (pendingWrite != null) {
    try {
      await pendingWrite;
    } on Object {
      // Best-effort wait before closing `/media`.
    }
    if (isTimedOut()) return;
  }
  await _closeOne(sockets.media, '/media', onError, isTimedOut);
  if (isTimedOut()) return;
  await mediaEnded;
  if (isTimedOut()) return;
  await _closeOne(sockets.control, '/control', onError, isTimedOut);
  if (isTimedOut()) return;
  await controlEnded;
}

Future<void> _closeOne(
  WebSocket socket,
  String path,
  void Function(Err<Object?>) onError,
  bool Function() isTimedOut,
) async {
  try {
    await socket.close();
  } on Object catch (error) {
    if (!isTimedOut()) {
      onError(
        Err<Object?>(
          id: 'link.close',
          message: 'Closing $path failed: $error',
          fix: 'Reconnect to AImation; frames queued on $path may be lost.',
        ),
      );
    }
  }
}

Future<({WebSocket ws, Socket raw})> _upgradeSocket(
  HttpClient client,
  Uri wsUri,
) async {
  final rng = Random.secure();
  final nonce = Uint8List.fromList(
    List<int>.generate(16, (_) => rng.nextInt(256)),
  );
  final wsKey = base64Encode(nonce);
  final httpsUri = wsUri.replace(scheme: 'https');
  final req = await client.openUrl('GET', httpsUri);
  req.headers
    ..set(HttpHeaders.connectionHeader, 'Upgrade')
    ..set(HttpHeaders.upgradeHeader, 'websocket')
    ..set('Sec-WebSocket-Version', '13')
    ..set('Sec-WebSocket-Key', wsKey);
  final res = await req.close();
  if (res.statusCode != HttpStatus.switchingProtocols) {
    await res.drain<void>();
    throw HttpException(
      'WebSocket upgrade to ${wsUri.path} refused with HTTP ${res.statusCode}.',
      uri: wsUri,
    );
  }
  final expectedAccept = base64Encode(
    sha1.convert(utf8.encode('$wsKey$_wsGuid')).bytes,
  );
  if (res.headers.value('sec-websocket-accept') != expectedAccept) {
    final socket = await res.detachSocket();
    socket.destroy();
    throw HttpException(
      'WebSocket upgrade to ${wsUri.path} returned invalid Sec-WebSocket-Accept.',
      uri: wsUri,
    );
  }
  final raw = await res.detachSocket();
  final ws = WebSocket.fromUpgradedSocket(raw, serverSide: false);
  return (ws: ws, raw: raw);
}

import 'dart:io';

import 'package:crypto/crypto.dart';

import 'link_target.dart';
import 'result.dart';

/// The two open TLS WebSockets of one link and the [HttpClient] that owns their connections.
typedef LinkSockets = ({
  HttpClient httpClient,
  WebSocket control,
  WebSocket media,
});

/// Opens `/control` then `/media` to [target], trusting only the certificate whose SHA-256 of DER equals the QR fingerprint.
///
/// The [HttpClient] carries no system roots, so every certificate reaches the
/// pin check. A refused certificate fails with `link.certificate`, any other
/// connect failure with `link.connect`; both release what was opened.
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
  return Ok((httpClient: httpClient, control: control, media: media));
}

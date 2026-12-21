import 'dart:math';

import 'protocol.dart';
import 'result.dart';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Generates a fresh 128-bit lowercase hex session ID (32 hex chars) per connection attempt.
String generateSessionId([Random? random]) {
  final rng = random ?? Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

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
  Uri get controlUri => _socketUri('/control');

  /// Media WebSocket URI (`wss://<host>:<wsPort>/media?key=<key>`).
  Uri get mediaUri => _socketUri('/media');

  /// Protocol v2 control WebSocket URI (`wss://<host>:<wsPort>/control?key=<key>&session=<sessionId>`).
  Uri controlUriFor(String sessionId) => _socketUri('/control', sessionId);

  /// Protocol v2 media WebSocket URI (`wss://<host>:<wsPort>/media?key=<key>&session=<sessionId>`).
  Uri mediaUriFor(String sessionId) => _socketUri('/media', sessionId);

  Uri _socketUri(String path, [String? sessionId]) => Uri(
    scheme: 'wss',
    host: host,
    port: wsPort,
    path: path,
    queryParameters: <String, String>{
      'key': key,
      if (sessionId != null && sessionId.isNotEmpty) 'session': sessionId,
    },
  );
}

Err<LinkTarget> _badUrl(String message) => Err(
  id: 'link.url',
  message: message,
  fix: 'Scan the QR code in AImation again.',
);

/// Parses a pairing QR URL (`https://<ip>:47613/?key=<k>&fp=<64hex>&v=2`).
Result<LinkTarget> parseLinkAddress(
  String qrUrl, {
  int wsPort = nativeLinkPort,
}) {
  final uri = Uri.tryParse(qrUrl);
  if (uri == null) {
    return _badUrl('Pairing address is not a valid URL.');
  }
  if (uri.scheme != 'https' || uri.host.isEmpty) {
    return _badUrl('Pairing address must use https with a host.');
  }
  final key = uri.queryParameters['key'] ?? '';
  if (key.isEmpty) {
    return _badUrl('Pairing address is missing its key.');
  }
  final fp = uri.queryParameters['fp'] ?? '';
  if (!_hex64.hasMatch(fp)) {
    return _badUrl(
      'Pairing address certificate fingerprint is not 64 lowercase hex characters.',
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

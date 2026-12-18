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
  Uri get controlUri => _socketUri('/control');

  /// Media WebSocket URI (`wss://<host>:<wsPort>/media?key=<key>`).
  Uri get mediaUri => _socketUri('/media');

  Uri _socketUri(String path) => Uri(
    scheme: 'wss',
    host: host,
    port: wsPort,
    path: path,
    queryParameters: <String, String>{'key': key},
  );
}

Err<LinkTarget> _badUrl(String message) => Err(
  id: 'link.url',
  message: message,
  fix: 'Scan the QR code in AImation again.',
);

/// Parses a pairing QR URL (`https://<ip>:47613/?key=<k>&fp=<64hex>&v=1`).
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

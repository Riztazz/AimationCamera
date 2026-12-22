/// Wire protocol version shared with AimationShared/phone-link/PROTOCOL.
const int linkProtocol = 3;

/// Binary frame header and ack stream id for live camera media.
const int liveMediaStream = 0;

/// Binary frame header and ack stream id for offline take upload media.
const int uploadMediaStream = 1;

/// Fixed byte length of the little-endian binary frame header on `/media`.
const int frameHeaderBytes = 96;

/// Four-byte ASCII magic prefix at offset 0 of every binary frame header.
const List<int> frameHeaderMagic = <int>[0x41, 0x49, 0x4D, 0x46];

/// Fixed byte length of the little-endian AIMD depth payload subheader.
const int aimdHeaderBytes = 16;

/// Four-byte ASCII magic prefix at offset 0 of every AIMD depth subheader.
const List<int> aimdHeaderMagic = <int>[0x41, 0x49, 0x4D, 0x44];

/// Hard cap in bytes for one uncompressed AIMD depth payload (8 MiB, covers up to 1080p uint16+conf).
const int maxAimdUncompressedBytes = 8 * 1024 * 1024;

/// TLS WebSocket port on the PC for `/control` and `/media`.
const int nativeLinkPort = 47614;

/// Interval between periodic phone status messages.
const Duration statusEvery = Duration(seconds: 1);

/// Wire protocol version shared with AimationShared/phone-link/PROTOCOL.
const int linkProtocol = 1;

/// Fixed byte length of the little-endian binary frame header on `/media`.
const int frameHeaderBytes = 96;

/// Four-byte ASCII magic prefix at offset 0 of every binary frame header.
const List<int> frameHeaderMagic = <int>[0x41, 0x49, 0x4D, 0x46];

/// TLS WebSocket port on the PC for `/control` and `/media`.
const int nativeLinkPort = 47614;

/// Number of clock sync samples kept in one selection window.
const int syncWindow = 8;

/// Interval between steady-state clock sync probes.
const Duration syncEvery = Duration(seconds: 2);

/// Interval between media sequence acknowledgements from the PC.
const Duration ackEvery = Duration(seconds: 1);

/// Interval between periodic phone status messages.
const Duration statusEvery = Duration(seconds: 1);

/// Maximum absolute timestamp magnitude accepted in clock sync (2^61 ns).
const int maxClockNs = 1 << 61;

/// Default close deadline before [PhoneLinkClient.close] hard-destroys stalled sockets.
const Duration defaultCloseTimeout = Duration(seconds: 5);

/// Default per-segment byte threshold before a take opens its next spool segment (16 MB).
const int defaultSpoolSegmentBytes = 16 * 1024 * 1024;

/// Default maximum total bytes retained across all spool segments (2 GB).
const int defaultSpoolMaxBytes = 2 * 1024 * 1024 * 1024;

/// Default minimum free device storage required before a take starts spooling (256 MB).
const int defaultSpoolMinFreeBytes = 256 * 1024 * 1024;

/// Default maximum in-flight byte budget read from disk per socket flush during drain (512 KB).
const int defaultDrainBudgetBytes = 512 * 1024;

/// Policy limits for the on-disk media spool and its reconnect drain.
final class SpoolPolicy {
  /// Soft byte threshold after which a take rolls to its next segment file.
  final int segmentBytes;

  /// Hard byte cap across all unacknowledged spool segments; past this, spooling stops for the take.
  final int maxBytes;

  /// Minimum free device storage required before a take begins spooling.
  final int minFreeBytes;

  /// Maximum bytes read from disk and flushed to the socket at once during reconnect drain.
  final int drainBudgetBytes;

  /// Creates a spool policy with production defaults.
  const SpoolPolicy({
    this.segmentBytes = defaultSpoolSegmentBytes,
    this.maxBytes = defaultSpoolMaxBytes,
    this.minFreeBytes = defaultSpoolMinFreeBytes,
    this.drainBudgetBytes = defaultDrainBudgetBytes,
  });
}

/// Connection lifecycle state reported by [PhoneLinkClient.connectionStates].
enum LinkConnectionState {
  /// Sockets are open and ready to exchange live messages.
  connected,

  /// A socket dropped; recorded frames are spooling while the link retries.
  reconnecting,

  /// The link is permanently closed.
  closed,
}

/// How long a link whose socket ended waits for its control socket to end
/// too, so an error the PC sent before closing is read before the link
/// decides to reconnect or close.
const Duration refusalReadWait = Duration(milliseconds: 250);

/// Retry cadence and timeout for automatic link reconnect after a socket drop.
final class ReconnectConfig {
  /// Delay between consecutive reconnect attempts (default 1 s).
  final Duration retryEvery;

  /// Total time spent retrying before giving up and closing (default 10 min).
  final Duration retryFor;

  /// Creates a reconnect policy, defaulting to retrying every 1 s for 10 min.
  const ReconnectConfig({
    this.retryEvery = const Duration(seconds: 1),
    this.retryFor = const Duration(minutes: 10),
  });
}

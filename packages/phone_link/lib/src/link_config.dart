/// Default close deadline before [PhoneLinkClient.close] hard-destroys stalled sockets.
const Duration defaultCloseTimeout = Duration(seconds: 5);

/// Default WebSocket ping interval applied to both `/control` and `/media` sockets (2 s).
const Duration defaultPingInterval = Duration(seconds: 2);

/// Default RX silence timeout after which both sockets are torn down (6 s).
const Duration defaultRxSilenceTimeout = Duration(seconds: 6);

/// Default write/stall timeout on `/media` before tearing down a half-open socket (3 s).
const Duration defaultMediaWriteTimeout = Duration(seconds: 3);

/// Bidirectional liveness and media stall detection policy for a Protocol v2 link.
final class LivenessConfig {
  /// WebSocket Ping interval set on both `/control` and `/media` (default 2 s).
  final Duration? pingInterval;

  /// Maximum RX silence on `/control` before tearing down the socket pair (default 6 s).
  final Duration? rxSilenceTimeout;

  /// Maximum time a `/media` write may block before triggering clean reconnect (default 3 s).
  final Duration mediaWriteTimeout;

  /// Creates a liveness policy with Protocol v2 defaults.
  const LivenessConfig({
    this.pingInterval = defaultPingInterval,
    this.rxSilenceTimeout = defaultRxSilenceTimeout,
    this.mediaWriteTimeout = defaultMediaWriteTimeout,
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

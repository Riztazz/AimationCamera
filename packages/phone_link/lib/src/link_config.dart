/// Default close deadline before [PhoneLinkClient.close] hard-destroys stalled sockets.
const Duration defaultCloseTimeout = Duration(seconds: 5);

/// Connection lifecycle state reported by [PhoneLinkClient.connectionStates].
enum LinkConnectionState {
  /// Sockets are open and ready to exchange live messages.
  connected,

  /// A socket dropped; recorded frames are spooling while the link retries.
  reconnecting,

  /// The link is permanently closed.
  closed,
}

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

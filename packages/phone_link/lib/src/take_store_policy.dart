/// Default per-segment byte threshold before a take rolls to its next `.aimf` file (16 MB).
const int defaultSegmentBytes = 16 * 1024 * 1024;

/// Free-space threshold at or above which all segments stay on disk until `saved` ACK (2 GB).
const int defaultPruneThresholdBytes = 2 * 1024 * 1024 * 1024;

/// Free-space threshold below which an active recording auto-stops and saves locally (512 MB).
const int defaultStopThresholdBytes = 512 * 1024 * 1024;

/// Default maximum in-flight byte budget read from disk per socket flush during drain (512 KB).
const int defaultDrainBudgetBytes = 512 * 1024;

/// Retention tier derived from current device free storage.
enum StorageTier {
  /// Free space >= 2 GB: keep all segments until the PC confirms `saved`.
  keepAll,

  /// 512 MB <= free space < 2 GB: prune fully-acked head segments during live takes.
  pruneAcked,

  /// Free space < 512 MB: auto-stop the active take cleanly and save locally.
  lowSpaceStop,
}

/// Policy limits for the persistent [TakeStore] and reconnect drain.
final class TakeStorePolicy {
  /// Soft byte threshold after which a take rolls to its next `.aimf` segment file.
  final int segmentBytes;

  /// Free-space floor below which fully-acked live head segments are pruned (default 2 GB).
  final int pruneThresholdBytes;

  /// Free-space floor below which recording cleanly auto-stops (default 512 MB).
  final int stopThresholdBytes;

  /// Maximum bytes read from disk and flushed to the socket at once during drain.
  final int drainBudgetBytes;

  /// Creates a take store policy with Protocol v2 defaults.
  const TakeStorePolicy({
    this.segmentBytes = defaultSegmentBytes,
    this.pruneThresholdBytes = defaultPruneThresholdBytes,
    this.stopThresholdBytes = defaultStopThresholdBytes,
    this.drainBudgetBytes = defaultDrainBudgetBytes,
  });
}

/// Classifies [freeBytes] against [policy]'s retention tiers.
///
/// An unread (`null`) storage reading defaults to [StorageTier.keepAll] so a
/// transient platform read error never aborts an active recording.
StorageTier classifyStorageTier(int? freeBytes, TakeStorePolicy policy) {
  if (freeBytes == null) return StorageTier.keepAll;
  if (freeBytes < policy.stopThresholdBytes) return StorageTier.lowSpaceStop;
  if (freeBytes < policy.pruneThresholdBytes) return StorageTier.pruneAcked;
  return StorageTier.keepAll;
}

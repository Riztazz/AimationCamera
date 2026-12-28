package games.reika.aimation.aimation_camera.camera.codec

/** One joined RGB frame ready to emit in monotonic [frameIndex] order. */
data class JoinedFrame<M, E>(
    val frameIndex: Long,
    val frameNumber: Long,
    val rawSensorNs: Long,
    val alignedCaptureNs: Long,
    val meta: M,
    val encoded: E,
    val usedFallbackMeta: Boolean = false,
)

/**
 * Bounded ordered ring that joins asynchronous Camera2 CaptureCallback events
 * (onCaptureStarted, onCaptureCompleted, onCaptureFailed) with MediaCodec
 * encoded outputs matched by presentation timestamp.
 *
 * Handles MediaCodec delivering encoded frames ahead of TotalCaptureResult
 * while preserving exact monotonic [frameIndex] ordering and gaps on drops.
 */
class FrameJoiner<M, E>(
    val capacity: Int = DEFAULT_CAPACITY,
    val maxLagFrames: Int = DEFAULT_MAX_LAG_FRAMES,
    val matchToleranceNs: Long = DEFAULT_MATCH_TOLERANCE_NS,
    val shiftedToleranceNs: Long = DEFAULT_SHIFTED_MATCH_TOLERANCE_NS,
) {
    init {
        require(capacity > 0) { "capacity must be positive" }
        require(maxLagFrames >= 0) { "maxLagFrames must be non-negative" }
        require(matchToleranceNs >= 0L) { "matchToleranceNs must be non-negative" }
        require(shiftedToleranceNs >= 0L) { "shiftedToleranceNs must be non-negative" }
    }

    private class Slot<M, E>(
        val frameIndex: Long,
        val frameNumber: Long,
        val rawSensorNs: Long,
        val alignedCaptureNs: Long,
        var meta: M? = null,
        var encoded: E? = null,
        var failed: Boolean = false,
    )

    private val slots = ArrayDeque<Slot<M, E>>(capacity)
    private val recentEmitted = ArrayDeque<Pair<Long, Long>>(capacity)
    private var nextFrameIndex: Long = 0L
    private var lastEmitted: Long = 0L
    private var dropped: Long = 0L

    /** Current number of in-flight slots in the ring. */
    val size: Int
        @Synchronized get() = slots.size

    /** Most recently emitted RGB frameIndex (0 before the first emission). */
    val lastEmittedFrameIndex: Long
        @Synchronized get() = lastEmitted

    /** Total number of slots dropped due to failure, lag expiry, or overflow. */
    val droppedCount: Long
        @Synchronized get() = dropped

    /** Records Camera2 onCaptureStarted, allocating the next monotonic frameIndex. */
    @Synchronized
    fun onCaptureStarted(frameNumber: Long, rawSensorNs: Long, alignedCaptureNs: Long): Long {
        if (slots.size >= capacity) {
            slots.removeFirst()
            dropped += 1L
        }
        val frameIndex = nextFrameIndex++
        slots.addLast(Slot(frameIndex, frameNumber, rawSensorNs, alignedCaptureNs))
        return frameIndex
    }

    /** Attaches [meta] from Camera2 onCaptureCompleted to the slot with [frameNumber]. */
    @Synchronized
    fun onCaptureCompleted(frameNumber: Long, meta: M): Boolean {
        val slot = slots.firstOrNull { it.frameNumber == frameNumber } ?: return false
        slot.meta = meta
        return true
    }

    /** Marks the slot with [frameNumber] failed so [drain] drops it cleanly at head. */
    @Synchronized
    fun onCaptureFailed(frameNumber: Long): Boolean {
        val slot = slots.firstOrNull { it.frameNumber == frameNumber } ?: return false
        slot.failed = true
        return true
    }

    /**
     * Attaches [encoded] MediaCodec output to the unmatched, non-failed slot
     * minimizing |slot.rawSensorNs - ptsUs * 1000L| within [matchToleranceNs],
     * or when [bootToMonoNs] is supplied (API 28-32 REALTIME camera with
     * CLOCK_MONOTONIC surface PTS), |slot.rawSensorNs - bootToMonoNs - ptsUs * 1000L|
     * within [shiftedToleranceNs].
     */
    @Synchronized
    fun onEncodedOutput(ptsUs: Long, encoded: E, bootToMonoNs: Long? = null): Boolean {
        val targetNs = ptsUs * 1_000L
        var bestSlot = findBestSlot(targetNs, shiftNs = 0L, toleranceNs = matchToleranceNs)
        if (bestSlot == null && bootToMonoNs != null) {
            bestSlot = findBestSlot(targetNs, shiftNs = bootToMonoNs, toleranceNs = shiftedToleranceNs)
        }
        if (bestSlot == null) return false
        bestSlot.encoded = encoded
        return true
    }

    /** Drains all ready head slots strictly in [frameIndex] order. */
    @Synchronized
    fun drain(
        fallbackMetaFactory: (frameIndex: Long, frameNumber: Long, alignedCaptureNs: Long) -> M,
    ): List<JoinedFrame<M, E>> {
        val emitted = ArrayList<JoinedFrame<M, E>>()
        while (slots.isNotEmpty()) {
            val head = slots.first()
            if (head.failed) {
                slots.removeFirst(); dropped += 1L; continue
            }
            val headEncoded = head.encoded
            val headMeta = head.meta
            if (headEncoded != null && headMeta != null) {
                slots.removeFirst()
                recordEmitted(head.frameIndex, head.rawSensorNs)
                emitted.add(
                    JoinedFrame(
                        head.frameIndex, head.frameNumber, head.rawSensorNs,
                        head.alignedCaptureNs, headMeta, headEncoded, usedFallbackMeta = false,
                    ),
                )
                continue
            }
            if (headEncoded == null) {
                if (countNewerWithEncoded() >= maxLagFrames) {
                    slots.removeFirst(); dropped += 1L; continue
                }
                break
            }
            if (slots.size - 1 >= maxLagFrames) {
                slots.removeFirst()
                val fallbackMeta = fallbackMetaFactory(head.frameIndex, head.frameNumber, head.alignedCaptureNs)
                recordEmitted(head.frameIndex, head.rawSensorNs)
                emitted.add(
                    JoinedFrame(
                        head.frameIndex, head.frameNumber, head.rawSensorNs,
                        head.alignedCaptureNs, fallbackMeta, headEncoded, usedFallbackMeta = true,
                    ),
                )
                continue
            }
            break
        }
        return emitted
    }

    /** Finds the RGB frame with smallest |rawSensorNs - rawDepthTimestampNs|. */
    @Synchronized
    fun nearestRgbFrameIndex(rawDepthTimestampNs: Long): Long {
        var bestIndex: Long? = null
        var bestDiff = Long.MAX_VALUE
        for ((frameIndex, rawSensorNs) in recentEmitted) {
            val diff = absDiff(rawSensorNs, rawDepthTimestampNs)
            if (diff < bestDiff) { bestDiff = diff; bestIndex = frameIndex }
        }
        for (slot in slots) {
            if (slot.failed) continue
            val diff = absDiff(slot.rawSensorNs, rawDepthTimestampNs)
            if (diff < bestDiff) { bestDiff = diff; bestIndex = slot.frameIndex }
        }
        return bestIndex ?: lastEmitted
    }

    /** Clears all in-flight slots, emitted history, and counters for a new session. */
    @Synchronized
    fun reset() {
        slots.clear()
        recentEmitted.clear()
        nextFrameIndex = 0L
        lastEmitted = 0L
        dropped = 0L
    }

    private fun findBestSlot(targetNs: Long, shiftNs: Long, toleranceNs: Long): Slot<M, E>? {
        var bestSlot: Slot<M, E>? = null
        var bestDiff = Long.MAX_VALUE
        for (slot in slots) {
            if (slot.failed || slot.encoded != null) continue
            val diff = absDiff(slot.rawSensorNs - shiftNs, targetNs)
            if (diff <= toleranceNs && diff < bestDiff) {
                bestDiff = diff
                bestSlot = slot
            }
        }
        return bestSlot
    }

    private fun recordEmitted(frameIndex: Long, rawSensorNs: Long) {
        lastEmitted = frameIndex
        if (recentEmitted.size >= capacity) recentEmitted.removeFirst()
        recentEmitted.addLast(frameIndex to rawSensorNs)
    }

    private fun countNewerWithEncoded(): Int {
        var count = 0
        for (i in 1 until slots.size) {
            if (slots[i].encoded != null) count += 1
        }
        return count
    }

    companion object {
        const val DEFAULT_CAPACITY: Int = 64
        const val DEFAULT_MAX_LAG_FRAMES: Int = 6
        const val DEFAULT_MATCH_TOLERANCE_NS: Long = 2_500L
        const val DEFAULT_SHIFTED_MATCH_TOLERANCE_NS: Long = 250_000L

        private fun absDiff(a: Long, b: Long): Long {
            val d = if (a >= b) a - b else b - a
            return if (d >= 0L) d else Long.MAX_VALUE
        }
    }
}

package games.reika.aimation.aimation_camera.camera.stream

import games.reika.aimation.aimation_camera.EncodedFrame
import games.reika.aimation.aimation_camera.FlutterError
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.suspendCancellableCoroutine

/** Per-frame metadata carried from camera capture through MediaCodec to Dart. */
data class FrameMetaData(
    val frameIndex: Long,
    val captureTimeNs: Long,
    val exposureNs: Long = 0L,
    val iso: Double = 0.0,
    val lensPosition: Double = 0.0,
    val fx: Double = 0.0, val fy: Double = 0.0, val cx: Double = 0.0, val cy: Double = 0.0,
    val zoom: Double = 1.0,
    val width: Long = 0L, val height: Long = 0L, val flags: Long = 0L,
    val gravityX: Double = 0.0, val gravityY: Double = 0.0, val gravityZ: Double = 0.0,
    val rotationRateX: Double = 0.0, val rotationRateY: Double = 0.0, val rotationRateZ: Double = 0.0,
)

/** One encoded packet ready to cross Pigeon (kind: 0=SPS/PPS, 1=key, 2=delta, 4=depth). */
data class EncodedPacket(
    val kind: Long,
    val meta: FrameMetaData,
    val annexB: ByteArray,
) {
    override fun equals(other: Any?): Boolean =
        this === other || (other is EncodedPacket && kind == other.kind && meta == other.meta && annexB.contentEquals(other.annexB))

    override fun hashCode(): Int =
        31 * (31 * kind.hashCode() + meta.hashCode()) + annexB.contentHashCode()
}

/**
 * Bounded encoded frame stream to Dart with atomic (SPS/PPS, IDR) key pair delivery.
 *
 * Overflow on H.264 enters skipping mode, increments droppedFrames, invokes onDrop
 * outside the lock, and resumes on the next keyframe. Depth packets drop silently
 * when skipping or full without incrementing droppedFrames or setting skipping.
 */
class FrameStream(val capacity: Int = CAPACITY) {
    init {
        require(capacity >= 2) { "FrameStream capacity must be at least 2." }
    }

    /** Asks the encoder for a keyframe after an H.264 drop. */
    @Volatile
    var onDrop: (() -> Unit)? = null

    private val lock = Any()
    private val buffer = ArrayDeque<EncodedFrame>(capacity)
    private var waiter: CancellableContinuation<EncodedFrame?>? = null
    private var terminalError: FlutterError? = null
    private var active = false
    private var skipping = false
    private var dropped = 0
    private var generation = 0

    /** H.264 frames dropped since the current stream opened. */
    val droppedFrames: Int
        get() = synchronized(lock) { dropped }

    /** Opens the stream Dart listens to; any prior collector closes cleanly. */
    fun open(): Flow<EncodedFrame> {
        val gen = resetForOpen()
        return flow {
            try {
                while (true) {
                    val frame = next(gen) ?: break
                    emit(frame)
                }
            } finally {
                cancel(gen)
            }
        }
    }

    /** Sends one H.264 packet, or drops it while waiting for a keyframe. */
    fun send(packet: EncodedPacket) = enqueue(listOf(packet), isKey = packet.kind == KIND_KEY, isDepth = false)

    /** Sends one depth packet without affecting H.264 skip or drop accounting. */
    fun sendDepth(packet: EncodedPacket) = enqueue(listOf(packet), isKey = false, isDepth = true)

    /** Enqueues (SPS/PPS, IDR) atomically or drops both together on overflow. */
    fun sendKeyPair(parameterSets: EncodedPacket?, keyFrame: EncodedPacket) {
        val batch = if (parameterSets != null) listOf(parameterSets, keyFrame) else listOf(keyFrame)
        enqueue(batch, isKey = true, isDepth = false)
    }

    /** Terminates the active stream with [error]. */
    fun fail(error: FlutterError) {
        val pending: CancellableContinuation<EncodedFrame?>?
        synchronized(lock) {
            if (!active) return
            buffer.clear()
            pending = waiter
            if (pending != null) {
                waiter = null
                active = false
            } else {
                terminalError = error
            }
        }
        if (pending != null && pending.isActive) pending.resumeWithException(error)
    }

    private fun enqueue(packets: List<EncodedPacket>, isKey: Boolean, isDepth: Boolean) {
        var dropHook: (() -> Unit)? = null
        var resumeWaiter: CancellableContinuation<EncodedFrame?>? = null
        var directFrame: EncodedFrame? = null

        synchronized(lock) {
            if (!active || terminalError != null) return
            if (skipping && !isKey) {
                if (!isDepth) dropped += 1
                return
            }
            val pending = waiter
            val hasWaiter = pending != null && pending.isActive && buffer.isEmpty()
            val afterCount = if (hasWaiter) packets.size - 1 else buffer.size + packets.size
            if (afterCount > capacity) {
                if (isDepth) return
                skipping = true
                dropped += 1
                dropHook = onDrop
            } else {
                if (isKey) skipping = false
                val frames = packets.map(::toEncodedFrame)
                if (hasWaiter) {
                    waiter = null
                    directFrame = frames[0]
                    resumeWaiter = pending
                    for (i in 1 until frames.size) buffer.addLast(frames[i])
                } else {
                    for (frame in frames) buffer.addLast(frame)
                }
            }
        }

        dropHook?.invoke()
        val target = resumeWaiter
        val frame = directFrame
        if (target != null && frame != null && target.isActive) target.resume(frame)
    }

    private fun resetForOpen(): Int {
        val previous: CancellableContinuation<EncodedFrame?>?
        val gen: Int
        synchronized(lock) {
            generation += 1
            gen = generation
            active = true
            skipping = false
            dropped = 0
            terminalError = null
            buffer.clear()
            previous = waiter
            waiter = null
        }
        if (previous != null && previous.isActive) previous.resume(null)
        return gen
    }

    private suspend fun next(gen: Int): EncodedFrame? = suspendCancellableCoroutine { cont ->
        var immediateFrame: EncodedFrame? = null
        var done = false
        var error: FlutterError? = null

        synchronized(lock) {
            when {
                !active || gen != generation || !cont.isActive -> done = true
                buffer.isNotEmpty() -> immediateFrame = buffer.removeFirst()
                terminalError != null -> {
                    error = terminalError
                    terminalError = null
                    active = false
                }
                else -> waiter = cont
            }
        }

        when {
            error != null -> cont.resumeWithException(error)
            done -> cont.resume(null)
            immediateFrame != null -> cont.resume(immediateFrame)
            else -> cont.invokeOnCancellation { cancel(gen) }
        }
    }

    private fun cancel(gen: Int) {
        val pending: CancellableContinuation<EncodedFrame?>?
        synchronized(lock) {
            if (gen != generation) return
            active = false
            buffer.clear()
            pending = waiter
            waiter = null
        }
        if (pending != null && pending.isActive) pending.resume(null)
    }

    companion object {
        const val CAPACITY = 120
        const val KIND_KEY = 1L

        private fun toEncodedFrame(packet: EncodedPacket): EncodedFrame {
            val m = packet.meta
            return EncodedFrame(
                stream = 0L, kind = packet.kind, flags = m.flags,
                frameIndex = m.frameIndex, captureTimeNs = m.captureTimeNs,
                exposureNs = m.exposureNs, iso = m.iso, lensPosition = m.lensPosition,
                fx = m.fx, fy = m.fy, cx = m.cx, cy = m.cy,
                zoom = m.zoom, width = m.width, height = m.height,
                gravityX = m.gravityX, gravityY = m.gravityY, gravityZ = m.gravityZ,
                rotationRateX = m.rotationRateX, rotationRateY = m.rotationRateY,
                rotationRateZ = m.rotationRateZ, bytes = packet.annexB,
            )
        }
    }
}

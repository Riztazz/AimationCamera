package games.reika.aimation.aimation_camera.camera

import android.view.Surface
import io.flutter.view.TextureRegistry
import kotlin.math.abs

/**
 * Owns Flutter's SurfaceProducer for the Live aim viewfinder and chooses a
 * bounded preview resolution that stays inside Camera2 guaranteed stream tables.
 */
class AimTexture {
    private val lock = Any()
    private var producer: TextureRegistry.SurfaceProducer? = null
    private var surfaceUsable: Boolean = false

    /** Invoked when Impeller/Flutter creates or restores the preview surface. */
    @Volatile
    var onSurfaceAvailable: (() -> Unit)? = null

    /** Invoked before Impeller/Flutter tears down the preview surface. */
    @Volatile
    var onSurfaceCleanup: (() -> Unit)? = null

    /** Registered Flutter external texture ID, or -1 before [register]. */
    val textureId: Long
        get() = synchronized(lock) { producer?.id() ?: -1L }

    /** Whether the Flutter backend handles surface crop and rotation natively. */
    val handlesCropAndRotation: Boolean
        get() = synchronized(lock) { producer?.handlesCropAndRotation() ?: false }

    /** Active preview [Surface], or null when unregistered or cleaned up. */
    val surface: Surface?
        get() = synchronized(lock) {
            val current = producer ?: return null
            if (!surfaceUsable) return null
            try {
                val s = current.surface
                if (s != null && s.isValid) s else null
            } catch (_: RuntimeException) {
                null
            }
        }

    /** Registers a new [TextureRegistry.SurfaceProducer] with Flutter. */
    fun register(registry: TextureRegistry) {
        val created = registry.createSurfaceProducer()
        created.setCallback(
            object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    synchronized(lock) { surfaceUsable = true }
                    onSurfaceAvailable?.invoke()
                }

                override fun onSurfaceCleanup() {
                    synchronized(lock) { surfaceUsable = false }
                    onSurfaceCleanup?.invoke()
                }
            },
        )
        val previous = synchronized(lock) {
            val prev = producer
            producer = created
            surfaceUsable = true
            prev
        }
        try { previous?.setCallback(null) } catch (_: RuntimeException) {}
        try { previous?.release() } catch (_: RuntimeException) {}
    }

    /** Updates the SurfaceProducer buffer size before Camera2 creates a session. */
    fun setSize(width: Int, height: Int) {
        if (width <= 0 || height <= 0) return
        val current = synchronized(lock) { producer } ?: return
        current.setSize(width, height)
    }

    /** Releases the SurfaceProducer and clears callbacks. */
    fun release() {
        val current = synchronized(lock) {
            val prev = producer
            producer = null
            surfaceUsable = false
            prev
        }
        try { current?.setCallback(null) } catch (_: RuntimeException) {}
        try { current?.release() } catch (_: RuntimeException) {}
    }

    companion object {
        private const val ASPECT_TOLERANCE = 0.02
        private const val PREFERRED_MAX_LONG = 1280
        private const val FALLBACK_MAX_LONG = 1920
        private const val FALLBACK_MAX_SHORT = 1080
        private const val PREFERRED_W = 1280
        private const val PREFERRED_H = 720
        private const val API_Q = 29

        /** Matches FlutterRenderer's SurfaceTexture vs ImageReader backend choice. */
        fun shouldAssumeHandlesCropAndRotation(sdkInt: Int, manufacturer: String): Boolean =
            sdkInt < API_Q ||
                (sdkInt == API_Q && manufacturer.equals("HUAWEI", ignoreCase = true))

        /**
         * Selects a Camera2 preview size matching the encoded aspect ratio within 0.02
         * and bounded to <= min(encW, 1280) on the long side (preferring 1280x720,
         * falling back to <= 1920x1080) so LIMITED/FULL devices never allocate two 4K
         * PRIV surfaces simultaneously.
         */
        fun selectPreviewSize(
            availableSizes: List<Pair<Int, Int>>,
            encW: Int,
            encH: Int,
        ): Pair<Int, Int>? {
            if (encW <= 0 || encH <= 0) return null
            val valid = availableSizes.filter { (w, h) -> w > 0 && h > 0 }
            if (valid.isEmpty()) return null

            val targetAspect = encW.toDouble() / encH.toDouble()
            val aspectMatches = valid.filter { (w, h) ->
                abs((w.toDouble() / h.toDouble()) - targetAspect) <= ASPECT_TOLERANCE
            }

            val capLong = minOf(maxOf(encW, encH), PREFERRED_MAX_LONG)
            val tier1 = aspectMatches.filter { (w, h) -> maxOf(w, h) <= capLong }
            if (tier1.isNotEmpty()) {
                if ((PREFERRED_W to PREFERRED_H) in tier1) {
                    return PREFERRED_W to PREFERRED_H
                }
                return tier1.maxBy { (w, h) -> w.toLong() * h.toLong() }
            }

            val tier2 = aspectMatches.filter { (w, h) ->
                maxOf(w, h) <= FALLBACK_MAX_LONG && minOf(w, h) <= FALLBACK_MAX_SHORT
            }
            if (tier2.isNotEmpty()) {
                return tier2.minBy { (w, h) -> w.toLong() * h.toLong() }
            }

            val bounded = valid.filter { (w, h) ->
                maxOf(w, h) <= FALLBACK_MAX_LONG && minOf(w, h) <= FALLBACK_MAX_SHORT
            }.ifEmpty { valid }
            return bounded.minWith(
                compareBy<Pair<Int, Int>> { (w, h) ->
                    abs((w.toDouble() / h.toDouble()) - targetAspect)
                }.thenByDescending { (w, h) -> w.toLong() * h.toLong() },
            )
        }
    }
}

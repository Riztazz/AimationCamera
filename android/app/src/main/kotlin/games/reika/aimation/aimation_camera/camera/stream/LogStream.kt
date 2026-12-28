package games.reika.aimation.aimation_camera.camera.stream

import android.util.Log
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

/**
 * Bounded native camera lifecycle log stream forwarded to Dart's PhoneLog.
 * Mirrors every emitted entry to android.util.Log (or an injected sink in tests).
 */
class LogStream(
    private val logSink: (level: String, message: String) -> Unit = ::defaultAndroidLog,
) {
    private val lock = Any()
    private var channel: Channel<String>? = null
    private var generation = 0

    /** Opens the stream Dart listens to; any prior collector closes cleanly. */
    fun open(): Flow<String> {
        val nextChannel = Channel<String>(
            capacity = CAPACITY,
            onBufferOverflow = BufferOverflow.DROP_OLDEST,
        )
        val previous: Channel<String>?
        val gen: Int
        synchronized(lock) {
            previous = channel
            generation += 1
            gen = generation
            channel = nextChannel
        }
        previous?.close()
        return flow {
            try {
                for (entry in nextChannel) {
                    emit(entry)
                }
            } finally {
                forget(gen, nextChannel)
            }
        }
    }

    /** Emits one `level:message` entry to Dart and mirrors it to the log sink. */
    fun emit(level: String, message: String) {
        logSink(level, message)
        val target = synchronized(lock) { channel }
        target?.trySend("$level:$message")
    }

    private fun forget(ended: Int, closing: Channel<String>) {
        synchronized(lock) {
            if (ended == generation) channel = null
        }
        closing.close()
    }

    companion object {
        const val CAPACITY = 64
        const val LOG_TAG = "AimationCamera"

        private fun defaultAndroidLog(level: String, message: String) {
            // Guard android.util.Log against non-Robolectric JVM unit tests.
            try {
                when (level) {
                    "error", "err" -> Log.e(LOG_TAG, message)
                    "warn" -> Log.w(LOG_TAG, message)
                    "debug" -> Log.d(LOG_TAG, message)
                    else -> Log.i(LOG_TAG, message)
                }
            } catch (_: RuntimeException) {
            }
        }
    }
}

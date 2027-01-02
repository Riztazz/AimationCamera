package games.reika.aimation.aimation_camera.camera.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import games.reika.aimation.aimation_camera.ClapDetectorEvent
import games.reika.aimation.aimation_camera.FlutterError
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

/**
 * Foreground-only on-device double-clap audio listener backed by Android [AudioRecord].
 *
 * Audio samples are analyzed in-memory by [ClapDetector] and discarded immediately:
 * nothing is recorded to disk or transmitted off the device.
 */
class ClapListener(
    private val log: (level: String, message: String) -> Unit,
) {
    private val streamLock = Any()
    private var channel: Channel<ClapDetectorEvent>? = null
    private var generation = 0

    private val runLock = Any()
    private val running = AtomicBoolean(false)
    private var audioRecord: AudioRecord? = null
    private var workerThread: Thread? = null

    /** Opens the stream Dart listens to; any prior collector closes cleanly. */
    fun open(): Flow<ClapDetectorEvent> {
        val nextChannel = Channel<ClapDetectorEvent>(
            capacity = STREAM_CAPACITY,
            onBufferOverflow = BufferOverflow.DROP_OLDEST,
        )
        val previous: Channel<ClapDetectorEvent>?
        val gen: Int
        synchronized(streamLock) {
            previous = channel
            generation += 1
            gen = generation
            channel = nextChannel
        }
        previous?.close()
        return flow {
            try {
                for (event in nextChannel) {
                    emit(event)
                }
            } finally {
                forgetStream(gen, nextChannel)
            }
        }
    }

    /** Starts the microphone listener (caller must have already granted RECORD_AUDIO). */
    fun start() {
        synchronized(runLock) {
            if (running.get()) return
            val opened = openAudioRecord()
                ?: throw FlutterError(
                    code = "camera.mic.unavailable",
                    message = "Could not open Android microphone for double-clap detection.",
                    details = "Close other apps using the microphone and retry.",
                )
            val (record, sampleRate, chunkShorts) = opened
            try {
                record.startRecording()
            } catch (e: IllegalStateException) {
                record.release()
                throw FlutterError(
                    code = "camera.mic.start",
                    message = "Could not start microphone capture: ${e.message}",
                    details = "Ensure no call or audio app holds the microphone exclusively.",
                )
            }
            audioRecord = record
            running.set(true)
            val thread = Thread(
                { runLoop(record, sampleRate, chunkShorts) },
                "AimationClapListener",
            ).apply {
                isDaemon = true
                start()
            }
            workerThread = thread
            log("info", "clap: Android listener started at $sampleRate Hz")
        }
    }

    /** Stops the microphone listener and releases [AudioRecord] immediately. */
    fun stop() {
        val recordToStop: AudioRecord?
        val threadToJoin: Thread?
        synchronized(runLock) {
            running.set(false)
            recordToStop = audioRecord
            audioRecord = null
            threadToJoin = workerThread
            workerThread = null
        }
        try {
            recordToStop?.stop()
        } catch (_: IllegalStateException) {
        }
        if (threadToJoin != null && threadToJoin !== Thread.currentThread()) {
            try {
                threadToJoin.join(500L)
            } catch (_: InterruptedException) {
            }
        }
        recordToStop?.release()
    }

    private fun runLoop(record: AudioRecord, sampleRate: Int, chunkShorts: Int) {
        val detector = ClapDetector(sampleRate)
        val buffer = ShortArray(chunkShorts)
        var lastEmitMs = 0L
        var lastAwaiting = false

        while (running.get()) {
            val read = try {
                record.read(buffer, 0, buffer.size)
            } catch (_: IllegalStateException) {
                break
            }
            if (read <= 0) {
                if (read == AudioRecord.ERROR_INVALID_OPERATION ||
                    read == AudioRecord.ERROR_DEAD_OBJECT
                ) {
                    break
                }
                continue
            }
            val result = detector.processPcm16(buffer, read)
            val awaiting = detector.awaitingSecondClap
            val triggered = result.event == ClapEvent.DOUBLE_CLAP_TRIGGERED
            val nowMs = SystemClock.elapsedRealtime()
            if (triggered || awaiting != lastAwaiting || (nowMs - lastEmitMs) >= EMIT_INTERVAL_MS) {
                lastEmitMs = nowMs
                lastAwaiting = awaiting
                emit(
                    ClapDetectorEvent(
                        triggered = triggered,
                        awaitingSecondClap = awaiting,
                        level01 = result.peakAbs.coerceIn(0.0, 1.0),
                    ),
                )
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun openAudioRecord(): Triple<AudioRecord, Int, Int>? {
        val sources = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                add(MediaRecorder.AudioSource.UNPROCESSED)
            }
            add(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            add(MediaRecorder.AudioSource.MIC)
        }
        val rates = intArrayOf(48_000, 44_100, 16_000)
        for (source in sources) {
            for (rate in rates) {
                val minBytes = AudioRecord.getMinBufferSize(
                    rate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                )
                if (minBytes <= 0) continue
                val chunkShorts = max(1024, minBytes / 2)
                val bufBytes = max(minBytes * 2, chunkShorts * 2 * 2)
                val candidate = try {
                    AudioRecord(
                        source,
                        rate,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        bufBytes,
                    )
                } catch (_: IllegalArgumentException) {
                    null
                }
                if (candidate != null && candidate.state == AudioRecord.STATE_INITIALIZED) {
                    return Triple(candidate, rate, chunkShorts)
                }
                candidate?.release()
            }
        }
        return null
    }

    private fun emit(event: ClapDetectorEvent) {
        val target = synchronized(streamLock) { channel }
        target?.trySend(event)
    }

    private fun forgetStream(ended: Int, closing: Channel<ClapDetectorEvent>) {
        synchronized(streamLock) {
            if (ended == generation) channel = null
        }
        closing.close()
    }

    companion object {
        private const val STREAM_CAPACITY = 32
        private const val EMIT_INTERVAL_MS = 66L
    }
}

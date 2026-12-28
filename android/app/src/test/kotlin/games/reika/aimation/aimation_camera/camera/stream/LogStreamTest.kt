package games.reika.aimation.aimation_camera.camera.stream

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class LogStreamTest {
    @Test
    fun emitFormatsEntriesAndMirrorsToLogSink() = runTest {
        val mirrored = mutableListOf<Pair<String, String>>()
        val logStream = LogStream { level, msg -> mirrored.add(level to msg) }
        val flow = logStream.open()

        logStream.emit("info", "camera started")
        logStream.emit("warn", "dropped 1 frame")

        assertEquals(listOf("info" to "camera started", "warn" to "dropped 1 frame"), mirrored)
        assertEquals(listOf("info:camera started", "warn:dropped 1 frame"), flow.take(2).toList())
    }

    @Test
    fun bufferIsBoundedAt64AndDropsOldest() = runTest {
        val logStream = LogStream { _, _ -> }
        val flow = logStream.open()

        for (i in 0 until 80) {
            logStream.emit("info", "line-$i")
        }

        val entries = flow.take(LogStream.CAPACITY).toList()
        assertEquals(64, entries.size)
        assertEquals("info:line-16", entries.first())
        assertEquals("info:line-79", entries.last())
    }

    @Test
    fun reopeningClosesPreviousCollectorAndDefaultSinkIsJvmSafe() = runTest {
        val logStream = LogStream()
        val first = async(UnconfinedTestDispatcher(testScheduler)) { logStream.open().toList() }
        val second = logStream.open()
        assertEquals(emptyList<String>(), first.await())

        logStream.emit("error", "boom")
        assertEquals(listOf("error:boom"), second.take(1).toList())
    }
}

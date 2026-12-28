package games.reika.aimation.aimation_camera.camera.stream

import games.reika.aimation.aimation_camera.EncodedFrame
import games.reika.aimation.aimation_camera.FlutterError
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class FrameStreamTest {
    private fun packet(kind: Long, index: Long, bytes: ByteArray = byteArrayOf(index.toByte())): EncodedPacket =
        EncodedPacket(
            kind = kind,
            meta = FrameMetaData(
                frameIndex = index,
                captureTimeNs = index * 16_666_666L,
                exposureNs = 8_000_000L,
                iso = 200.0,
                lensPosition = 0.5,
                fx = 1000.0, fy = 1000.0, cx = 960.0, cy = 540.0,
                zoom = 1.0,
                width = 1920L, height = 1080L, flags = 0x30L,
                gravityX = 0.0, gravityY = -1.0, gravityZ = 0.0,
                rotationRateX = 0.1, rotationRateY = 0.2, rotationRateZ = 0.3,
            ),
            annexB = bytes,
        )

    @Test
    fun deliversEncodedFrameWithAllMetadataFieldsIntact() = runTest {
        val stream = FrameStream()
        val flow = stream.open()
        val payload = byteArrayOf(0, 0, 0, 1, 0x65)
        stream.send(packet(kind = 1L, index = 7L, bytes = payload))

        val frames = flow.take(1).toList()
        assertEquals(1, frames.size)
        val f = frames[0]
        assertEquals(0L, f.stream)
        assertEquals(1L, f.kind)
        assertEquals(7L, f.frameIndex)
        assertEquals(1920L, f.width)
        assertEquals(1080L, f.height)
        assertEquals(-1.0, f.gravityY, 1e-9)
        assertEquals(0.3, f.rotationRateZ, 1e-9)
        assertArrayEquals(payload, f.bytes)
    }

    @Test
    fun sendKeyPairEnqueuesBothOrDropsBothAtomically() = runTest {
        val stream = FrameStream(capacity = 3)
        var dropCallbacks = 0
        stream.onDrop = { dropCallbacks += 1 }
        val flow = stream.open()

        // Fill 2 of 3 slots -> only 1 slot left -> (SPS/PPS, IDR) must BOTH drop, zero orphan kind=0.
        stream.send(packet(kind = 2L, index = 1L))
        stream.send(packet(kind = 2L, index = 2L))
        stream.sendKeyPair(packet(kind = 0L, index = 3L), packet(kind = 1L, index = 3L))

        assertEquals(1, stream.droppedFrames)
        assertEquals(1, dropCallbacks)

        // Drain the 2 buffered deltas, verify no orphan kind=0 arrived.
        val firstTwo = flow.take(2).toList()
        assertEquals(listOf(1L, 2L), firstTwo.map { it.frameIndex })
        assertTrue(firstTwo.all { it.kind == 2L })
    }

    @Test
    fun overflowEntersSkippingCallsOnDropOutsideLockAndResumesOnKeyPair() = runTest {
        val stream = FrameStream(capacity = 3)
        val observedDropsInHook = mutableListOf<Int>()
        stream.onDrop = { observedDropsInHook.add(stream.droppedFrames) }

        val flow = stream.open()
        stream.send(packet(kind = 2L, index = 1L))
        stream.send(packet(kind = 2L, index = 2L))
        stream.send(packet(kind = 2L, index = 3L))
        // 4th delta overflows -> enters skipping, increments dropped, calls onDrop outside lock.
        stream.send(packet(kind = 2L, index = 4L))
        // 5th delta dropped while skipping without re-triggering onDrop.
        stream.send(packet(kind = 2L, index = 5L))

        assertEquals(2, stream.droppedFrames)
        assertEquals(listOf(1), observedDropsInHook)

        // Drain buffer so room exists, then send delta (still skipping!) and key pair (resumes!).
        val received = mutableListOf<EncodedFrame>()
        val job = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            flow.collect { received.add(it) }
        }
        assertEquals(listOf(1L, 2L, 3L), received.map { it.frameIndex })

        stream.send(packet(kind = 2L, index = 6L))
        assertEquals(3, stream.droppedFrames)
        assertEquals(3, received.size)

        stream.sendKeyPair(packet(kind = 0L, index = 7L), packet(kind = 1L, index = 7L))
        stream.send(packet(kind = 2L, index = 8L))

        assertEquals(listOf(1L, 2L, 3L, 7L, 7L, 8L), received.map { it.frameIndex })
        assertEquals(listOf(2L, 2L, 2L, 0L, 1L, 2L), received.map { it.kind })
        job.cancel()
    }

    @Test
    fun depthPacketsDropSilentlyWhenFullOrSkippingWithoutAffectingH264State() = runTest {
        val stream = FrameStream(capacity = 2)
        var dropHooks = 0
        stream.onDrop = { dropHooks += 1 }
        val flow = stream.open()

        stream.send(packet(kind = 2L, index = 1L))
        stream.send(packet(kind = 2L, index = 2L))
        // Buffer is full: depth packet drops silently, does NOT increment droppedFrames or set skipping.
        stream.sendDepth(packet(kind = 4L, index = 2L))
        assertEquals(0, stream.droppedFrames)
        assertEquals(0, dropHooks)

        val received = mutableListOf<EncodedFrame>()
        val job = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            flow.collect { received.add(it) }
        }
        // Because skipping was NOT set, the next delta is delivered normally!
        stream.send(packet(kind = 2L, index = 3L))
        stream.sendDepth(packet(kind = 4L, index = 3L))
        assertEquals(listOf(2L, 2L, 2L, 4L), received.map { it.kind })
        job.cancel()

        // Now test depth dropped while skipping does not increment droppedFrames.
        val flow2 = stream.open()
        stream.send(packet(kind = 2L, index = 10L))
        stream.send(packet(kind = 2L, index = 11L))
        stream.send(packet(kind = 2L, index = 12L)) // overflows -> skipping=true, dropped=1
        stream.sendDepth(packet(kind = 4L, index = 12L))
        assertEquals(1, stream.droppedFrames)
        assertEquals(1, dropHooks)
        assertEquals(2, flow2.take(2).toList().size)
    }

    @Test
    fun defaultCapacityIs120() = runTest {
        val stream = FrameStream()
        assertEquals(120, FrameStream.CAPACITY)
        var dropped = false
        stream.onDrop = { dropped = true }
        stream.open()
        repeat(120) { i -> stream.send(packet(kind = 2L, index = i.toLong())) }
        assertEquals(0, stream.droppedFrames)
        assertTrue(!dropped)
        stream.send(packet(kind = 2L, index = 120L))
        assertEquals(1, stream.droppedFrames)
        assertTrue(dropped)
    }

    @Test
    fun reopeningClosesPriorCollectorAndFailTerminatesActiveFlow() = runTest {
        val stream = FrameStream()
        val first = async(UnconfinedTestDispatcher(testScheduler)) { stream.open().toList() }
        val secondFlow = stream.open()
        assertEquals(emptyList<EncodedFrame>(), first.await())

        var caught: FlutterError? = null
        val job = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            try {
                secondFlow.collect { }
            } catch (e: FlutterError) {
                caught = e
            }
        }
        val expected = FlutterError("camera.encoder.output", "failed", "retry")
        stream.fail(expected)
        job.join()
        assertEquals(expected, caught)

        // Fail before collection starts clears buffered packets and delivers error immediately.
        val thirdFlow = stream.open()
        stream.send(packet(kind = 2L, index = 1L))
        stream.fail(expected)
        stream.send(packet(kind = 2L, index = 2L)) // ignored after fail
        var caught2: FlutterError? = null
        try {
            thirdFlow.toList()
        } catch (e: FlutterError) {
            caught2 = e
        }
        assertEquals(expected, caught2)
    }

    @Test
    fun failOrReopenMidKeyPairNeverEmitsOrphanParameterSets() = runTest {
        val stream = FrameStream()
        val expected = FlutterError("camera.encoder.output", "stop", "retry")
        val received = mutableListOf<EncodedFrame>()
        var caught: FlutterError? = null

        val job = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            try {
                stream.open().collect { frame ->
                    received.add(frame)
                    if (frame.kind == 0L) stream.fail(expected)
                }
            } catch (e: FlutterError) {
                caught = e
            }
        }
        stream.sendKeyPair(packet(kind = 0L, index = 42L), packet(kind = 1L, index = 42L))
        job.join()

        // Both SPS/PPS (kind=0) and its paired IDR (kind=1) are delivered before fail() terminates the stream.
        assertEquals(listOf(0L, 1L), received.map { it.kind })
        assertEquals(expected, caught)

        // Same atomic guarantee when open() replaces the stream mid-pair.
        val received2 = mutableListOf<EncodedFrame>()
        val job2 = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            stream.open().collect { frame ->
                received2.add(frame)
                if (frame.kind == 0L) stream.open()
            }
        }
        stream.sendKeyPair(packet(kind = 0L, index = 99L), packet(kind = 1L, index = 99L))
        job2.join()
        assertEquals(listOf(0L, 1L), received2.map { it.kind })
    }
}

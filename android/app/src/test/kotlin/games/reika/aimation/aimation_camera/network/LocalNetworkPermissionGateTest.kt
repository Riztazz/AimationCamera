package games.reika.aimation.aimation_camera.network

import android.content.pm.PackageManager
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalNetworkPermissionGateTest {
    @Test
    fun sdkBelow37BypassesCheckAndPrompt() = runTest {
        var checkCalls = 0
        var requestCalls = 0
        val gate = LocalNetworkPermissionGate(
            sdkInt = 36,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = {
                checkCalls++
                false
            },
            requestPermission = { _, _ -> requestCalls++ },
            runOnMainThread = { it.run() },
        )

        assertTrue(gate.isGranted())
        assertTrue(gate.ensureGranted())
        assertEquals(0, checkCalls)
        assertEquals(0, requestCalls)
    }

    @Test
    fun sdk37AlreadyGrantedDoesNotPrompt() = runTest {
        var checkCalls = 0
        var requestCalls = 0
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = {
                checkCalls++
                true
            },
            requestPermission = { _, _ -> requestCalls++ },
            runOnMainThread = { it.run() },
        )

        assertTrue(gate.ensureGranted())
        assertEquals(1, checkCalls)
        assertEquals(0, requestCalls)
    }

    @Test
    fun sdk37PromptsAndResolvesGranted() = runTest {
        var requestedPermissions: Array<String>? = null
        var requestedCode = -1
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = { false },
            requestPermission = { permissions, code ->
                requestedPermissions = permissions
                requestedCode = code
            },
            runOnMainThread = { it.run() },
        )

        val pending = async { gate.ensureGranted() }
        testScheduler.runCurrent()

        assertEquals(LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK, requestedCode)
        assertEquals(
            listOf(LocalNetworkPermissionGate.PERMISSION_ACCESS_LOCAL_NETWORK),
            requestedPermissions?.toList(),
        )
        assertFalse(pending.isCompleted)

        val handled = gate.onRequestPermissionsResult(
            LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            arrayOf(LocalNetworkPermissionGate.PERMISSION_ACCESS_LOCAL_NETWORK),
            intArrayOf(PackageManager.PERMISSION_GRANTED),
        )
        assertTrue(handled)
        assertTrue(pending.await())
    }

    @Test
    fun sdk37PromptsAndResolvesDenied() = runTest {
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = { false },
            requestPermission = { _, _ -> },
            runOnMainThread = { it.run() },
        )

        val pending = async { gate.ensureGranted() }
        testScheduler.runCurrent()

        val handled = gate.onRequestPermissionsResult(
            LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            arrayOf(LocalNetworkPermissionGate.PERMISSION_ACCESS_LOCAL_NETWORK),
            intArrayOf(PackageManager.PERMISSION_DENIED),
        )
        assertTrue(handled)
        assertFalse(pending.await())
    }

    @Test
    fun concurrentCallersCoalesceIntoSingleRequest() = runTest {
        var requestCalls = 0
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = { false },
            requestPermission = { _, _ -> requestCalls++ },
            runOnMainThread = { it.run() },
        )

        val first = async { gate.ensureGranted() }
        val second = async { gate.ensureGranted() }
        testScheduler.runCurrent()

        assertEquals(1, requestCalls)
        assertFalse(first.isCompleted)
        assertFalse(second.isCompleted)

        gate.onRequestPermissionsResult(
            LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            arrayOf(LocalNetworkPermissionGate.PERMISSION_ACCESS_LOCAL_NETWORK),
            intArrayOf(PackageManager.PERMISSION_GRANTED),
        )
        assertTrue(first.await())
        assertTrue(second.await())
    }

    @Test
    fun cancelPendingResolvesWaitingCallersWithFalse() = runTest {
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = { false },
            requestPermission = { _, _ -> },
            runOnMainThread = { it.run() },
        )

        val first = async { gate.ensureGranted() }
        val second = async { gate.ensureGranted() }
        testScheduler.runCurrent()

        gate.cancelPending()

        assertFalse(first.await())
        assertFalse(second.await())
    }

    @Test
    fun ignoresUnrelatedRequestCode() = runTest {
        val gate = LocalNetworkPermissionGate(
            sdkInt = 37,
            requestCode = LocalNetworkPermissionGate.REQUEST_CODE_LOCAL_NETWORK,
            checkGranted = { false },
            requestPermission = { _, _ -> },
            runOnMainThread = { it.run() },
        )

        val pending = async { gate.ensureGranted() }
        testScheduler.runCurrent()

        val handled = gate.onRequestPermissionsResult(
            99999,
            arrayOf(LocalNetworkPermissionGate.PERMISSION_ACCESS_LOCAL_NETWORK),
            intArrayOf(PackageManager.PERMISSION_GRANTED),
        )
        assertFalse(handled)
        assertFalse(pending.isCompleted)

        gate.cancelPending()
        assertFalse(pending.await())
    }
}

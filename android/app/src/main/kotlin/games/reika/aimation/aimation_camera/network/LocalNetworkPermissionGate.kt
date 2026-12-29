package games.reika.aimation.aimation_camera.network

import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CompletableDeferred

/**
 * Gates LAN connections behind Android 17+ (`SDK_INT >= 37`) runtime
 * `ACCESS_LOCAL_NETWORK` permission, coalescing concurrent callers onto a
 * single system dialog.
 */
class LocalNetworkPermissionGate internal constructor(
    private val sdkInt: Int,
    private val requestCode: Int,
    private val checkGranted: () -> Boolean,
    private val requestPermission: (Array<String>, Int) -> Unit,
    private val runOnMainThread: (Runnable) -> Unit,
) {
    constructor(
        activity: Activity,
        requestCode: Int = REQUEST_CODE_LOCAL_NETWORK,
        sdkInt: Int = Build.VERSION.SDK_INT,
    ) : this(
        sdkInt = sdkInt,
        requestCode = requestCode,
        checkGranted = {
            ContextCompat.checkSelfPermission(activity, PERMISSION_ACCESS_LOCAL_NETWORK) ==
                PackageManager.PERMISSION_GRANTED
        },
        requestPermission = { permissions, code ->
            ActivityCompat.requestPermissions(activity, permissions, code)
        },
        runOnMainThread = defaultMainRunner(),
    )

    private val lock = Any()
    private val waiters = mutableListOf<(Boolean) -> Unit>()
    private var requestInFlight = false

    /**
     * Returns true when `ACCESS_LOCAL_NETWORK` is not required on this Android
     * version (`sdkInt < 37`) or has already been granted.
     */
    fun isGranted(): Boolean {
        if (sdkInt < MIN_SDK_RUNTIME_PERMISSION) return true
        return checkGranted()
    }

    /**
     * Ensures local network access is granted, requesting runtime permission on
     * Android 17+ when needed and invoking [onResult] on the main thread.
     */
    fun ensureGranted(onResult: (Boolean) -> Unit) {
        if (isGranted()) {
            runOnMainThread(Runnable { onResult(true) })
            return
        }

        var shouldRequest = false
        synchronized(lock) {
            waiters.add(onResult)
            if (!requestInFlight) {
                requestInFlight = true
                shouldRequest = true
            }
        }

        if (shouldRequest) {
            requestOnMainThread()
        }
    }

    /**
     * Suspends until local network access is granted or denied, coalescing
     * concurrent callers onto a single permission dialog.
     */
    suspend fun ensureGranted(): Boolean {
        if (isGranted()) return true
        val deferred = CompletableDeferred<Boolean>()
        ensureGranted { granted -> deferred.complete(granted) }
        return deferred.await()
    }

    /** Completes a pending local network permission request from Activity.onRequestPermissionsResult. */
    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != this.requestCode) return false
        completeAll(resolveGrant(permissions, grantResults))
        return true
    }

    /** Fails any awaiting callers during activity teardown so callers do not hang. */
    fun cancelPending() {
        completeAll(false)
    }

    private fun requestOnMainThread() {
        runOnMainThread(
            Runnable {
                if (isGranted()) {
                    completeAll(true)
                    return@Runnable
                }
                try {
                    requestPermission(arrayOf(PERMISSION_ACCESS_LOCAL_NETWORK), requestCode)
                } catch (_: RuntimeException) {
                    completeAll(false)
                }
            },
        )
    }

    private fun completeAll(granted: Boolean) {
        val callbacks = synchronized(lock) {
            requestInFlight = false
            val copy = waiters.toList()
            waiters.clear()
            copy
        }
        if (callbacks.isEmpty()) return
        runOnMainThread(
            Runnable {
                for (callback in callbacks) {
                    callback(granted)
                }
            },
        )
    }

    private fun resolveGrant(
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val idx = permissions.indexOf(PERMISSION_ACCESS_LOCAL_NETWORK)
        if (idx >= 0 && idx < grantResults.size) {
            return grantResults[idx] == PackageManager.PERMISSION_GRANTED
        }
        if (grantResults.isNotEmpty()) {
            return grantResults[0] == PackageManager.PERMISSION_GRANTED
        }
        return isGranted()
    }

    companion object {
        const val PERMISSION_ACCESS_LOCAL_NETWORK: String = "android.permission.ACCESS_LOCAL_NETWORK"
        const val MIN_SDK_RUNTIME_PERMISSION: Int = 37
        const val REQUEST_CODE_LOCAL_NETWORK: Int = 47614
        const val CHANNEL_NAME: String = "games.reika.aimation/local_network_permission"

        private fun defaultMainRunner(): (Runnable) -> Unit {
            val mainHandler = Handler(Looper.getMainLooper())
            return { task ->
                if (Looper.myLooper() == Looper.getMainLooper()) {
                    task.run()
                } else {
                    mainHandler.post(task)
                }
            }
        }
    }
}

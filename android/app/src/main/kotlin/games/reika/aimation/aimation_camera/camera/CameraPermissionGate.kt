package games.reika.aimation.aimation_camera.camera

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import games.reika.aimation.aimation_camera.FlutterError
import kotlinx.coroutines.CompletableDeferred

/**
 * Suspends Pigeon calls until Android CAMERA permission is granted, coalescing
 * concurrent callers onto a single system permission dialog.
 */
class CameraPermissionGate(
    private val activity: Activity,
    private val requestCode: Int = REQUEST_CODE_CAMERA,
) {
    private val lock = Any()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pending: CompletableDeferred<Boolean>? = null

    /** Returns true when CAMERA permission is currently granted. */
    fun isGranted(): Boolean =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED

    /**
     * Ensures CAMERA permission is granted, requesting it if necessary.
     * Throws [FlutterError] with code `camera.permission` when denied.
     */
    suspend fun ensureGranted() {
        if (isGranted()) return

        var shouldRequest = false
        val deferred = synchronized(lock) {
            val active = pending
            if (active != null && active.isActive) {
                active
            } else {
                shouldRequest = true
                CompletableDeferred<Boolean>().also { pending = it }
            }
        }

        if (shouldRequest) {
            requestOnMainThread(deferred)
        }

        if (!deferred.await()) {
            throw FlutterError(
                code = "camera.permission",
                message = "Camera permission was denied.",
                details = "Grant camera permission in Android Settings and retry.",
            )
        }
    }

    /** Completes a pending camera permission request from Activity.onRequestPermissionsResult. */
    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != this.requestCode) return false
        val granted = resolveGrant(permissions, grantResults)
        val waiting = synchronized(lock) {
            val current = pending
            pending = null
            current
        }
        waiting?.complete(granted)
        return true
    }

    /** Fails any awaiting callers during activity teardown so coroutines do not hang. */
    fun cancelPending() {
        val waiting = synchronized(lock) {
            val current = pending
            pending = null
            current
        }
        waiting?.complete(false)
    }

    private fun requestOnMainThread(deferred: CompletableDeferred<Boolean>) {
        val launch = Runnable {
            if (isGranted()) {
                val waiting = synchronized(lock) {
                    if (pending === deferred) pending = null
                    deferred
                }
                waiting.complete(true)
                return@Runnable
            }
            try {
                ActivityCompat.requestPermissions(
                    activity,
                    arrayOf(Manifest.permission.CAMERA),
                    requestCode,
                )
            } catch (_: RuntimeException) {
                val waiting = synchronized(lock) {
                    if (pending === deferred) pending = null
                    deferred
                }
                waiting.complete(false)
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            launch.run()
        } else {
            mainHandler.post(launch)
        }
    }

    private fun resolveGrant(
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val idx = permissions.indexOf(Manifest.permission.CAMERA)
        if (idx >= 0 && idx < grantResults.size) {
            return grantResults[idx] == PackageManager.PERMISSION_GRANTED
        }
        if (grantResults.isNotEmpty()) {
            return grantResults[0] == PackageManager.PERMISSION_GRANTED
        }
        return isGranted()
    }

    companion object {
        const val REQUEST_CODE_CAMERA: Int = 47613
    }
}

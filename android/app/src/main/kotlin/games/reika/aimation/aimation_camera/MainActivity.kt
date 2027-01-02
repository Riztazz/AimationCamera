package games.reika.aimation.aimation_camera

import android.os.Build
import android.view.WindowManager
import games.reika.aimation.aimation_camera.camera.AimTexture
import games.reika.aimation.aimation_camera.camera.CameraApiImpl
import games.reika.aimation.aimation_camera.camera.CameraPermissionGate
import games.reika.aimation.aimation_camera.camera.audio.AudioPermissionGate
import games.reika.aimation.aimation_camera.network.LocalNetworkPermissionGate
import games.reika.aimation.aimation_camera.probe.ProbeApiHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Flutter host activity registering the Android Camera2 Pigeon backend,
 * SurfaceProducer aim texture, runtime permission gate, and Dart entrypoint args.
 */
class MainActivity : FlutterActivity() {
    private var permissionGate: CameraPermissionGate? = null
    private var audioPermissionGate: AudioPermissionGate? = null
    private var localNetworkPermissionGate: LocalNetworkPermissionGate? = null
    private var localNetworkChannel: MethodChannel? = null
    private var aimTexture: AimTexture? = null
    private var cameraApi: CameraApiImpl? = null
    private var probeApi: ProbeApiHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val gate = CameraPermissionGate(this)
        val audioGate = AudioPermissionGate(this)
        val localNetGate = LocalNetworkPermissionGate(this)
        val texture = AimTexture().apply { register(flutterEngine.renderer) }
        val api = CameraApiImpl(
            context = applicationContext,
            permissionGate = gate,
            audioPermissionGate = audioGate,
            aimTexture = texture,
            setKeepScreenOn = ::updateKeepScreenOn,
        )
        val probe = ProbeApiHandler(
            context = this,
            permissionGate = gate,
            runOnUiThread = ::runOnUiThread,
        )
        permissionGate = gate
        audioPermissionGate = audioGate
        localNetworkPermissionGate = localNetGate
        aimTexture = texture
        cameraApi = api
        probeApi = probe
        CameraApi.setUp(flutterEngine.dartExecutor.binaryMessenger, api)
        ProbeHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, probe)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            LocalNetworkPermissionGate.CHANNEL_NAME,
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureGranted" -> localNetGate.ensureGranted { granted ->
                    result.success(granted)
                }
                else -> result.notImplemented()
            }
        }
        localNetworkChannel = channel
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        localNetworkChannel?.setMethodCallHandler(null)
        localNetworkChannel = null
        ProbeHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
        CameraApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
        probeApi = null
        disposeCamera()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        cameraApi?.onHostResume()
    }

    override fun onDestroy() {
        disposeCamera()
        super.onDestroy()
    }

    override fun getDartEntrypointArgs(): List<String> {
        val args = ArrayList<String>(2)
        args.add("--takes-dir=${File(noBackupFilesDir, "takes").absolutePath}")
        val handlesRotation = aimTexture?.handlesCropAndRotation
            ?: AimTexture.shouldAssumeHandlesCropAndRotation(Build.VERSION.SDK_INT, Build.MANUFACTURER.orEmpty())
        if (handlesRotation) {
            args.add("--aim-handles-rotation")
        }
        return args
    }

    @Suppress("DEPRECATION")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (permissionGate?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        if (audioPermissionGate?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        if (localNetworkPermissionGate?.onRequestPermissionsResult(requestCode, permissions, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun updateKeepScreenOn(keepOn: Boolean) {
        runOnUiThread {
            if (keepOn) {
                window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    private fun disposeCamera() {
        cameraApi?.dispose()
        cameraApi = null
        permissionGate?.cancelPending()
        permissionGate = null
        audioPermissionGate?.cancelPending()
        audioPermissionGate = null
        localNetworkPermissionGate?.cancelPending()
        localNetworkPermissionGate = null
        aimTexture?.release()
        aimTexture = null
    }
}

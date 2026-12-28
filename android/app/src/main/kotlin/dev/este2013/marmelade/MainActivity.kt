package dev.este2013.marmelade

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingAudioAccess: MethodChannel.Result? = null

    private val audioPermission: String
        get() =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.READ_MEDIA_AUDIO
            } else {
                Manifest.permission.READ_EXTERNAL_STORAGE
            }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "marmelade/storage")
            .setMethodCallHandler { call, result ->
                if (call.method == "requestAudioAccess") {
                    requestAudioAccess(result)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun requestAudioAccess(result: MethodChannel.Result) {
        if (checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        // One dialog at a time: an earlier request still open is answered "no".
        pendingAudioAccess?.success(false)
        pendingAudioAccess = result
        requestPermissions(arrayOf(audioPermission), AUDIO_ACCESS_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != AUDIO_ACCESS_REQUEST) return
        pendingAudioAccess?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
        )
        pendingAudioAccess = null
    }

    private companion object {
        const val AUDIO_ACCESS_REQUEST = 4201
    }
}

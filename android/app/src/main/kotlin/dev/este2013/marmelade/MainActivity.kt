package dev.este2013.marmelade

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings
import android.view.View
import android.view.WindowInsets
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingAudioAccess: MethodChannel.Result? = null
    private var pendingFolder: MethodChannel.Result? = null
    private var pendingDelete: MethodChannel.Result? = null
    private var keyboardShown = false

    private val audioPermission: String
        get() =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.READ_MEDIA_AUDIO
            } else {
                Manifest.permission.READ_EXTERNAL_STORAGE
            }

    // Up to Android 10, adding music to a folder takes a permission of its own.
    private val audioPermissions: Array<String>
        get() =
            if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.Q) {
                arrayOf(audioPermission, Manifest.permission.WRITE_EXTERNAL_STORAGE)
            } else {
                arrayOf(audioPermission)
            }

    // One engine for as long as the process lives, whatever happens to the
    // activity. Leaving with Back can finish the activity while the audio thread
    // goes on; a second engine started then crashes on the first one's audio.
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        engine ?: FlutterEngine(context.applicationContext).also { engine = it }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        findViewById<View>(android.R.id.content)?.setOnApplyWindowInsetsListener { view, insets ->
            val shown = insets.isVisible(WindowInsets.Type.ime())
            if (keyboardShown && !shown) measureAgain()
            keyboardShown = shown
            view.onApplyWindowInsets(insets)
        }
    }

    override fun onResume() {
        super.onResume()
        measureAgain()
    }

    // Flutter keeps the room of the keyboard while that slides away, and can be
    // left with it once it is gone: an empty box over the bottom half of the
    // app, until the app is left and opened again. Asking for the measures anew
    // puts it right. Twice, for a phone that is slow to slide it away.
    private fun measureAgain() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val view = window.decorView
        for (delay in longArrayOf(600, 2000)) view.postDelayed({ view.requestApplyInsets() }, delay)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppUpdates.register(flutterEngine, applicationContext)
        Sharing.register(flutterEngine, applicationContext)
        AudioDecoder.register(flutterEngine)
        NearbyLinks.register(this, flutterEngine.dartExecutor.binaryMessenger)
        MediaControls.attach(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "marmelade/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestAudioAccess" -> requestAudioAccess(result)
                    "hasAudioAccess" -> result.success(hasAudioAccess())
                    "openAppSettings" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null),
                            ),
                        )
                        result.success(null)
                    }
                    "keepScreenOn" -> {
                        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(null)
                    }
                    "hearNearbyDevices" -> {
                        hearNearbyDevices(call.arguments == true)
                        result.success(null)
                    }
                    "announceFile" -> {
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            arrayOf(call.arguments as String),
                            null,
                            null,
                        )
                        result.success(null)
                    }
                    "deleteFiles" -> deleteFiles(call.arguments<List<String>>().orEmpty(), result)
                    "pickFolder" -> pickFolder(result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun hearNearbyDevices(on: Boolean) {
        val lock = nearbyLock ?: (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createMulticastLock("marmelade:nearby")
            .apply { setReferenceCounted(false) }
            .also { nearbyLock = it }
        if (on) lock.acquire() else if (lock.isHeld) lock.release()
        NearbyLinks.followWifi(this, on)
    }

    private fun requestAudioAccess(result: MethodChannel.Result) {
        if (audioPermissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            result.success(true)
            return
        }
        // One dialog at a time: an earlier request still open is answered "no".
        pendingAudioAccess?.success(false)
        pendingAudioAccess = result
        requestPermissions(audioPermissions, AUDIO_ACCESS_REQUEST)
    }

    private fun hasAudioAccess(): Boolean =
        checkSelfPermission(audioPermission) == PackageManager.PERMISSION_GRANTED

    // Files another app put there, or a computer over a cable. From Android 11 on
    // only the person can allow that, in a dialog of the system.
    private fun deleteFiles(paths: List<String>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.success(false)
            return
        }
        pendingDelete?.success(false)
        pendingDelete = null
        try {
            val audio = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
            val uris = paths.chunked(200).flatMap { some ->
                @Suppress("DEPRECATION")
                val data = MediaStore.Audio.Media.DATA
                val marks = some.joinToString(",") { "?" }
                contentResolver.query(
                    audio,
                    arrayOf(MediaStore.Audio.Media._ID),
                    "$data IN ($marks)",
                    some.toTypedArray(),
                    null,
                )?.use { rows ->
                    buildList { while (rows.moveToNext()) add(ContentUris.withAppendedId(audio, rows.getLong(0))) }
                }.orEmpty()
            }
            if (uris.isEmpty()) {
                result.success(false)
                return
            }
            pendingDelete = result
            val question = MediaStore.createDeleteRequest(contentResolver, uris)
            @Suppress("DEPRECATION")
            startIntentSenderForResult(question.intentSender, DELETE_REQUEST, null, 0, 0, 0)
        } catch (error: Exception) {
            pendingDelete = null
            result.error("deleteFiles", error.message, null)
        }
    }

    private fun pickFolder(result: MethodChannel.Result) {
        pendingFolder?.success(null)
        pendingFolder = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(Folders.pickerIntent(), FOLDER_REQUEST)
        } catch (error: Exception) {
            pendingFolder = null
            result.error("pickFolder", error.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == DELETE_REQUEST) {
            pendingDelete?.success(resultCode == RESULT_OK)
            pendingDelete = null
            return
        }
        if (requestCode != FOLDER_REQUEST) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingFolder ?: return
        pendingFolder = null
        val tree = data?.data
        if (resultCode != RESULT_OK || tree == null) {
            result.success(null)
            return
        }
        try {
            val path = Folders.pathOf(this, tree)
            if (path == null) {
                result.error("noPath", "That folder is not on this device.", tree.authority)
            } else {
                result.success(path)
            }
        } catch (error: Exception) {
            result.error("pickFolder", error.message, null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (NearbyLinks.answered(requestCode, grantResults) || requestCode != AUDIO_ACCESS_REQUEST) return
        pendingAudioAccess?.success(
            grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED,
        )
        pendingAudioAccess = null
    }

    private companion object {
        const val AUDIO_ACCESS_REQUEST = 4201
        const val FOLDER_REQUEST = 4202
        const val DELETE_REQUEST = 4203

        var engine: FlutterEngine? = null
        var nearbyLock: WifiManager.MulticastLock? = null
    }
}

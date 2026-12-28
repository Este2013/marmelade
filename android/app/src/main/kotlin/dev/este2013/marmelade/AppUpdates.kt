package dev.este2013.marmelade

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hands a downloaded update to Android's installer.
 *
 * The installer does the rest: it asks the person, refuses a package signed with
 * another key, keeps the app's data, and offers to open the new version.
 */
object AppUpdates {
    private const val APK = "application/vnd.android.package-archive"

    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "marmelade/updates")
            .setMethodCallHandler { call, result ->
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    result.success(install(context, File(call.argument<String>("path")!!)))
                } catch (error: Exception) {
                    result.error("install", error.message, null)
                }
            }
    }

    /** False when the person first has to allow this app to install apps. */
    private fun install(context: Context, apk: File): Boolean {
        // Before Android 8 this was one switch for the whole device, and the
        // installer itself points to it.
        val allowed =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                context.packageManager.canRequestPackageInstalls()
        val intent =
            if (allowed) {
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", apk)
                Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, APK)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } else {
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}"),
                )
            }
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return allowed
    }
}

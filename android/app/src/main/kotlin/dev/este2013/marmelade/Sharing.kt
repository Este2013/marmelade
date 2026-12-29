package dev.este2013.marmelade

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Hands a text, or the log, to whichever app the person picks. */
object Sharing {
    fun register(engine: FlutterEngine, context: Context) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "marmelade/sharing")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "shareFile" -> {
                            shareFile(context, File(call.argument<String>("path")!!))
                            result.success(null)
                        }
                        "shareText" -> {
                            share(
                                context,
                                Intent(Intent.ACTION_SEND)
                                    .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("subject"))
                                    .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text")),
                            )
                            result.success(null)
                        }
                        "describeDevice" ->
                            result.success(
                                "${Build.MANUFACTURER} ${Build.MODEL}, " +
                                    "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
                            )
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("sharing", error.message, null)
                }
            }
    }

    /** Only this one file, and only for the app that is picked. */
    private fun shareFile(context: Context, file: File) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.updates", file)
        share(
            context,
            Intent(Intent.ACTION_SEND)
                .putExtra(Intent.EXTRA_STREAM, uri)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .apply { clipData = android.content.ClipData.newRawUri(null, uri) },
        )
    }

    private fun share(context: Context, intent: Intent) {
        context.startActivity(
            Intent.createChooser(intent.setType("text/plain"), null)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }
}

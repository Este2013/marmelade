package dev.este2013.marmelade

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import java.io.File

/**
 * Asks for a folder with the system's own picker, and says where it is.
 *
 * The app reads music by path. The picker answers with a document address
 * instead, which has to be turned into one -- for a memory card as well, which
 * the file_selector plugin refuses to do.
 */
object Folders {
    private const val STORAGE = "com.android.externalstorage.documents"
    private const val DOWNLOADS = "com.android.providers.downloads.documents"

    fun pickerIntent(): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)

    /** The path of a picked folder, or null when it is not one on this device. */
    fun pathOf(context: Context, tree: Uri): String? {
        val id = DocumentsContract.getTreeDocumentId(tree)
        return when (tree.authority) {
            STORAGE -> storagePath(context, id)
            DOWNLOADS -> when {
                id == "downloads" -> publicFolder(Environment.DIRECTORY_DOWNLOADS).path
                id.startsWith("raw:") -> id.removePrefix("raw:")
                else -> null
            }
            // A cloud drive, or another app's files: nothing with a path.
            else -> null
        }
    }

    /** Ids read "volume:folder/inside/it", with nothing after the colon at the top. */
    private fun storagePath(context: Context, id: String): String? {
        val volume = id.substringBefore(':')
        val inside = id.substringAfter(':', "")
        val root = when (volume) {
            "primary" -> Environment.getExternalStorageDirectory()
            "home" -> publicFolder(Environment.DIRECTORY_DOCUMENTS)
            else -> volumeRoot(context, volume)
        } ?: return null
        return if (inside.isEmpty()) root.path else File(root, inside).path
    }

    /** Where a memory card or USB drive is. */
    private fun volumeRoot(context: Context, uuid: String): File? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val storage = context.getSystemService(StorageManager::class.java)
            storage.storageVolumes
                .firstOrNull { it.uuid.equals(uuid, ignoreCase = true) }
                ?.directory
                ?.let { return it }
        }
        return File("/storage/$uuid").takeIf { it.exists() }
    }

    private fun publicFolder(name: String): File =
        Environment.getExternalStoragePublicDirectory(name)
}

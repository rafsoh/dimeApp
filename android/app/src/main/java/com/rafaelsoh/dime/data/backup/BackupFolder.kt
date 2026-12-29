package com.rafaelsoh.dime.data.backup

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.io.IOException

/**
 * A folder the person picked outside Dime, such as Documents, a memory card or one another app syncs. Automatic backups
 * are copied there too, so they outlive deleting Dime. Keeps the newest [keep].
 */
class BackupFolder(private val files: ContentResolver, private val keep: Int = 14) {
    /** Keeps access to [tree] across restarts. */
    fun take(tree: Uri) = files.takePersistableUriPermission(tree, ACCESS)

    fun release(tree: Uri) {
        runCatching { files.releasePersistableUriPermission(tree, ACCESS) }
    }

    /** The folder's own name, or null when it's gone or Dime lost access to it. */
    fun name(tree: Uri): String? = try {
        files.query(document(tree), arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    } catch (_: Exception) {
        // Providers throw whatever they like for a folder that's gone.
        null
    }

    /** Writes [text] as [name]. Throws [IOException] when it can't. */
    fun write(tree: Uri, name: String, text: String) {
        try {
            val file = DocumentsContract.createDocument(files, document(tree), "application/json", name) ?: throw IOException("Couldn't make $name")
            try {
                files.openOutputStream(file, "w")?.use { it.write(text.toByteArray()) } ?: throw IOException("Couldn't open $name")
            } catch (error: Exception) {
                // Never leaves half a backup behind.
                runCatching { DocumentsContract.deleteDocument(files, file) }
                throw error
            }
            prune(tree)
        } catch (error: IOException) {
            throw error
        } catch (error: Exception) {
            throw IOException("Couldn't write to the backup folder", error)
        }
    }

    private fun prune(tree: Uri) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val backups = mutableListOf<Pair<Long, String>>()
        files.query(children, arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
            while (it.moveToNext()) {
                // Only Dime's own files, whatever else is in there.
                val seconds = NAME.matchEntire(it.getString(1).orEmpty())?.groupValues?.get(1)?.toLongOrNull() ?: continue
                backups += seconds to it.getString(0)
            }
        }
        backups.sortedByDescending { it.first }.drop(keep).forEach { (_, id) ->
            runCatching { DocumentsContract.deleteDocument(files, DocumentsContract.buildDocumentUriUsingTree(tree, id)) }
        }
    }

    private fun document(tree: Uri) = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private companion object {
        const val ACCESS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        val NAME = Regex("""backup-(\d+)-\d+\.json""")
    }
}

package dev.hyperlane.hyperlane

import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.FileInputStream

/**
 * Turns `content://` URIs (from the file picker or from "Share to Hyperlane")
 * into paths the Dart transfer engine can read with ordinary file calls.
 *
 * Most providers hand out a real, seekable file. Hyperlane keeps that file
 * descriptor open and gives Dart `/proc/self/fd/N`, which opens the same file
 * again: no copy at all, even for a 4 GB video. Providers that only stream
 * (some cloud apps) are copied into the cache first.
 */
class SharedFiles(private val context: Context) {
    private val held = mutableMapOf<String, ParcelFileDescriptor>()
    private val cacheDir get() = File(context.cacheDir, "outgoing")

    /** Removes copies left over from an earlier run. */
    fun clearCopies() {
        cacheDir.deleteRecursively()
    }

    /** Opens every URI it can. Blocking: call it off the main thread. */
    fun open(uris: List<Uri>): List<Map<String, Any>> = uris.mapNotNull { uri ->
        try {
            openOne(uri)
        } catch (e: Exception) {
            null
        }
    }

    /**
     * Opens every file under a folder picked with the system's folder picker,
     * keeping the folder structure in each file's name, e.g.
     * `Camera/2026/IMG_1.jpg`. Each open file holds a descriptor, so very
     * large folders are cut at [limit] files. Blocking.
     */
    fun openTree(tree: Uri): Map<String, Any> {
        val limit = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) 10000 else 800
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        val rootName = displayName(DocumentsContract.buildDocumentUriUsingTree(tree, rootId))
            .ifBlank { "folder" }
        val out = mutableListOf<Map<String, Any>>()
        var skipped = 0

        fun walk(docId: String, rel: String, depth: Int) {
            if (depth > 32) return
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
            val columns = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            )
            context.contentResolver.query(children, columns, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0) ?: continue
                    val name = (c.getString(1) ?: "file").replace(Regex("[/\\\\]"), "_")
                    val path = "$rel/$name"
                    if (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                        walk(id, path, depth + 1)
                    } else if (out.size >= limit) {
                        skipped++
                    } else {
                        val opened = try {
                            openOne(DocumentsContract.buildDocumentUriUsingTree(tree, id), path)
                        } catch (e: Exception) {
                            null
                        }
                        if (opened != null) out.add(opened) else skipped++
                    }
                }
            }
        }

        walk(rootId, rootName, 0)
        return mapOf("files" to out, "skipped" to skipped)
    }

    private fun openOne(uri: Uri, relativeName: String? = null): Map<String, Any>? {
        val name = relativeName ?: displayName(uri)
        val pfd = context.contentResolver.openFileDescriptor(uri, "r") ?: return null
        val size = pfd.statSize
        if (size >= 0 && seekable(pfd)) {
            val path = "/proc/self/fd/${pfd.fd}"
            // Make sure the path really opens before handing it out.
            val reopens = try {
                FileInputStream(path).close()
                true
            } catch (e: Exception) {
                false
            }
            if (reopens) {
                synchronized(held) { held[path] = pfd }
                return mapOf("path" to path, "name" to name, "size" to size)
            }
        }
        pfd.close()

        val dir = cacheDir.apply { mkdirs() }
        val out = File(dir, "${System.nanoTime()}-${name.substringAfterLast('/').replace(Regex("[/\\\\]"), "_")}")
        val input = context.contentResolver.openInputStream(uri) ?: return null
        input.use { src -> out.outputStream().use { dst -> src.copyTo(dst, 1 shl 20) } }
        return mapOf("path" to out.absolutePath, "name" to name, "size" to out.length())
    }

    private fun seekable(pfd: ParcelFileDescriptor): Boolean = try {
        Os.lseek(pfd.fileDescriptor, 0, OsConstants.SEEK_CUR)
        true
    } catch (e: Exception) {
        false
    }

    private fun displayName(uri: Uri): String {
        try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c ->
                    if (c.moveToFirst()) {
                        val name = c.getString(0)
                        if (!name.isNullOrBlank()) return name
                    }
                }
        } catch (e: Exception) {
            // Fall through to the URI's last segment.
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "file"
    }

    /** Closes descriptors and deletes copies that Dart no longer needs. */
    fun release(paths: List<String>) {
        for (path in paths) {
            val pfd = synchronized(held) { held.remove(path) }
            if (pfd != null) {
                try {
                    pfd.close()
                } catch (e: Exception) {
                }
            } else if (path.startsWith(cacheDir.absolutePath)) {
                File(path).delete()
            }
        }
    }
}

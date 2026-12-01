package com.kuzayengineering.lockbox

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Where the camera app saves a photo or video taken from the Lockbox camera
 * widget: a file in Lockbox's own private storage (not the gallery). Lockbox
 * encrypts it straight away and deletes it. Not exported; the camera app
 * only gets temporary access to the one file it was given.
 */
class CaptureProvider : ContentProvider() {
    companion object {
        fun dir(context: android.content.Context) = File(context.noBackupFilesDir, "capture")
        fun uriFor(context: android.content.Context, name: String): Uri =
            Uri.parse("content://${context.packageName}.capture/${Uri.encode(name)}")
    }

    override fun onCreate() = true

    private fun fileFor(uri: Uri): File {
        val name = uri.lastPathSegment ?: throw FileNotFoundException()
        if (name.startsWith(".") || name.contains('/') || name.contains('\\')) throw FileNotFoundException()
        return File(dir(context!!), name)
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        val f = fileFor(uri)
        f.parentFile?.mkdirs()
        return ParcelFileDescriptor.open(f, ParcelFileDescriptor.parseMode(mode))
    }

    override fun getType(uri: Uri): String =
        if (uri.lastPathSegment?.endsWith(".mp4") == true) "video/mp4" else "image/jpeg"

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor {
        val f = fileFor(uri)
        return MatrixCursor(arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)).apply {
            addRow(arrayOf<Any>(f.name, f.length()))
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?) = 0
}

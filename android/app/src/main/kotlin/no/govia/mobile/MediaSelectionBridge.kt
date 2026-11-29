package no.govia.mobile

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/** Picker cache only; no network, account data, or navigation state. */
internal class MediaSelectionBridge(private val context: Context) {
    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "needsLegacyStorage") {
            result.success(Build.VERSION.SDK_INT < 29)
            return
        }
        if (call.method != "videoThumbnail" && call.method != "saveCapture") {
            result.notImplemented()
            return
        }
        worker.execute {
            try {
                val file = pickerFile(call.argument<String>("path"))
                val value = if (call.method == "videoThumbnail") thumbnail(file) else {
                    saveCapture(file, call.argument<Boolean>("video") == true)
                    null
                }
                main.post { result.success(value) }
            } catch (_: Exception) {
                main.post { result.error("media_selection_failed", "Kunne ikke behandle lokal mediefil.", null) }
            }
        }
    }

    private fun pickerFile(path: String?): File {
        require(!path.isNullOrBlank())
        val file = File(path).canonicalFile
        val roots = listOfNotNull(context.cacheDir, context.externalCacheDir)
        require(roots.any { file.path.startsWith(it.canonicalPath + File.separator) })
        require(file.isFile && file.length() > 0)
        return file
    }

    private fun thumbnail(file: File): ByteArray? {
        // Avoid decoding an unbounded full-resolution video frame on older Android.
        if (Build.VERSION.SDK_INT < 27) return null
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.path)
            val bitmap = retriever.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 256, 256) ?: return null
            try {
                return ByteArrayOutputStream().use { out ->
                    if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 82, out)) null else out.toByteArray()
                }
            } finally { bitmap.recycle() }
        } finally { retriever.release() }
    }

    private fun saveCapture(file: File, video: Boolean) {
        val extension = file.extension.lowercase().takeIf { it.matches(Regex("[a-z0-9]{1,8}")) }
            ?: if (video) "mp4" else "jpg"
        val name = "GoVia_${System.currentTimeMillis()}_${UUID.randomUUID().toString().take(8)}.$extension"
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: if (video) "video/mp4" else "image/jpeg"
        val directory = if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
        if (Build.VERSION.SDK_INT >= 29) {
            val resolver = context.contentResolver
            val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$directory/GoVia")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values) ?: error("Unable to reserve gallery file")
            try {
                val expected = file.length()
                val copied = file.inputStream().use { input ->
                    val output = resolver.openOutputStream(uri) ?: error("Unable to open gallery file")
                    output.use { input.copyTo(it, 64 * 1024) }
                }
                check(copied == expected)
                check(resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null) == 1)
            } catch (failure: Exception) {
                resolver.delete(uri, null, null)
                throw failure
            }
        } else {
            @Suppress("DEPRECATION")
            val folder = File(Environment.getExternalStoragePublicDirectory(directory), "GoVia")
            check(folder.isDirectory || folder.mkdirs())
            val target = File(folder, name)
            try {
                check(file.inputStream().use { input -> target.outputStream().use { input.copyTo(it, 64 * 1024) } } == file.length())
                MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf(mime), null)
            } catch (failure: Exception) {
                target.delete()
                throw failure
            }
        }
    }
}

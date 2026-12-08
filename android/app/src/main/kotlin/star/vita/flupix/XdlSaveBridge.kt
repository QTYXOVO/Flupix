package star.vita.flupix

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 把下载好的临时媒体文件转存到系统相册（Android 10+）或应用外部目录。
 */
class XdlSaveBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        private const val CHANNEL = "flupix/xdl_save"
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveMediaFile" -> saveMediaFile(call, result)
            else -> result.notImplemented()
        }
    }

    private fun saveMediaFile(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val displayName = call.argument<String>("displayName")
        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
        val folder = call.argument<String>("folder") ?: "Flupix/X"
        if (path.isNullOrBlank() || displayName.isNullOrBlank()) {
            result.error("invalid_args", "缺少文件路径或文件名", null)
            return
        }

        Thread {
            try {
                val source = File(path)
                if (!source.exists()) {
                    throw IllegalStateException("临时文件不存在")
                }
                val location = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveToMediaStore(source, displayName, mimeType, folder)
                } else {
                    saveToAppDirectory(source, displayName)
                }
                mainHandler.post { result.success(location) }
            } catch (t: Throwable) {
                mainHandler.post {
                    result.error("save_failed", t.message ?: "保存失败", null)
                }
            }
        }.start()
    }

    private fun saveToMediaStore(
        source: File,
        displayName: String,
        mimeType: String,
        folder: String,
    ): String {
        val isVideo = mimeType.startsWith("video/")
        val resolver = context.contentResolver
        val collection = if (isVideo) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val relativePath = if (isVideo) "Movies/$folder" else "Pictures/$folder"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("无法创建媒体记录")
        try {
            resolver.openOutputStream(uri)?.use { output ->
                source.inputStream().use { input -> input.copyTo(output) }
            } ?: throw IllegalStateException("无法写入媒体")
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (t: Throwable) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Throwable) {
            }
            throw t
        }
        return uri.toString()
    }

    private fun saveToAppDirectory(source: File, displayName: String): String {
        val root = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: context.filesDir
        val directory = File(root, "Flupix${File.separator}X")
        if (!directory.exists()) {
            directory.mkdirs()
        }
        var target = File(directory, displayName)
        var suffix = 1
        while (target.exists()) {
            val dot = displayName.lastIndexOf('.')
            val stem = if (dot <= 0) displayName else displayName.substring(0, dot)
            val extension = if (dot <= 0) "" else displayName.substring(dot)
            target = File(directory, "${stem}_${suffix++}$extension")
        }
        source.copyTo(target, overwrite = false)
        return target.absolutePath
    }
}

package com.vidcraft.studio

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import java.io.File
import java.io.IOException

/**
 * 将视频写入 `Movies/<Album>`，音频写入 `Music/<Album>`。
 * 以 1MB 缓冲流式拷贝，全程不经过 Dart 内存；Android 10+ 使用 MediaStore
 * IS_PENDING 避免半文件被相册/音乐库提前索引；Android 9 及以下音频回退写入
 * 应用专属外部音乐目录（无需 WRITE_EXTERNAL_STORAGE 权限）并触发媒体扫描。
 */
object VideoGallerySaver {

    private const val COPY_BUFFER_BYTES = 1024 * 1024

    fun save(
        context: Context,
        sourcePath: String,
        album: String,
        displayName: String? = null,
    ): Uri {
        val source = File(sourcePath)
        val name = sanitizeName(displayName ?: source.name)
        val ext = name.substringAfterLast('.', source.extension).lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "video/*"
        val collection =
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        return insertAndCopy(
            context = context,
            collection = collection,
            source = source,
            displayName = name,
            relativePath = "${Environment.DIRECTORY_MOVIES}/$album",
            mimeType = mime,
        )
    }

    fun saveAudio(
        context: Context,
        sourcePath: String,
        displayName: String,
        album: String,
    ): String {
        val source = File(sourcePath)
        val name = sanitizeName(displayName.ifBlank { source.name })
        val ext = name.substringAfterLast('.', source.extension).lowercase()
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "audio/*"

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val baseDir = context.getExternalFilesDir(Environment.DIRECTORY_MUSIC)
                ?: context.filesDir
            val targetDir = File(baseDir, album).apply { mkdirs() }
            var target = File(targetDir, name)
            var counter = 1
            while (target.exists()) {
                val stem = name.substringBeforeLast('.')
                target = File(targetDir, "$stem ($counter).$ext")
                counter++
            }
            target.outputStream().use { out ->
                source.inputStream().use { it.copyTo(out, COPY_BUFFER_BYTES) }
            }
            MediaScannerConnection.scanFile(
                context, arrayOf(target.absolutePath), arrayOf(mime), null
            )
            return target.absolutePath
        }

        val collection =
            MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = insertAndCopy(
            context = context,
            collection = collection,
            source = source,
            displayName = name,
            relativePath = "${Environment.DIRECTORY_MUSIC}/$album",
            mimeType = mime,
        )
        return uri.toString()
    }

    private fun insertAndCopy(
        context: Context,
        collection: Uri,
        source: File,
        displayName: String,
        relativePath: String,
        mimeType: String,
    ): Uri {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values)
            ?: throw IOException("MediaStore-Eintrag nicht angelegt")
        try {
            val output = resolver.openOutputStream(uri)
                ?: throw IOException("Kein Ausgabestrom für $uri")
            output.use { out ->
                source.inputStream().use { it.copyTo(out, COPY_BUFFER_BYTES) }
            }
            resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
        } catch (e: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            throw e
        }
        return uri
    }

    private fun sanitizeName(name: String): String =
        name.replace(Regex("[\\u0000-\\u001f/\"\\\\:*?<>|]"), "_")
            .trim()
            .ifEmpty { "output" }
}

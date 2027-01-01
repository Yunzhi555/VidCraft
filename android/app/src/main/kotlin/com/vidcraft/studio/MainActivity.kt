package com.vidcraft.studio

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.media.MediaCodecList
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import android.view.View
import android.webkit.MimeTypeMap
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.charset.Charset

class MainActivity : FlutterActivity() {

    companion object {
        const val ACTION_SHARED_VIDEO = "com.androho.simplevideoconverter.SHARED_VIDEO"
        private const val GALLERY_ALBUM = "VidCraft"
        private const val AUDIO_ALBUM = "VidCraft"
    }

    // MethodChannel 名称保持与原分支一致，Dart 侧无需改动既有常量。
    private val SERVICE_CHANNEL = "com.androho.simplevideoconverter/conversion_service"
    private val GALLERY_CHANNEL = "com.androho.simplevideoconverter/gallery"
    private val SYSTEM_BARS_CHANNEL = "com.androho.simplevideoconverter/system_bars"
    private val SUBTITLES_CHANNEL = "com.androho.simplevideoconverter/subtitles"
    private val LANGUAGES_CHANNEL = "com.androho.simplevideoconverter/languages"

    private val originalVideoPicker = OriginalVideoPicker(this)
    private var systemBarsColor: Int? = null
    private var systemBarsDark: Boolean? = null
    private var sharedVideoChannel: MethodChannel? = null
    private var pendingSharedVideo: Uri? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        (application as SimpleVideoConverterApplication).getMainFlutterEngine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applySystemBarStyle()
        if (savedInstanceState == null) receiveSharedVideo(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveSharedVideo(intent)
    }

    private fun receiveSharedVideo(intent: Intent?) {
        pendingSharedVideo = sharedVideoUri(intent) ?: return
        sharedVideoChannel?.invokeMethod("sharedVideoAvailable", null)
    }

    private fun sharedVideoUri(intent: Intent?): Uri? {
        if (intent?.action != ACTION_SHARED_VIDEO) return null
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val uri = intent.data ?: return null
        if (uri.scheme != "content" || uri.authority == "$packageName.fileProvider") return null
        return uri
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (originalVideoPicker.onActivityResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onResume() {
        super.onResume()
        applySystemBarStyle()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SERVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                                != PackageManager.PERMISSION_GRANTED
                        ) {
                            ActivityCompat.requestPermissions(
                                this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0
                            )
                        }
                        result.success(null)
                    }
                    "startService" -> {
                        try {
                            val fileName = call.argument<String>("fileName") ?: ""
                            val intent = Intent(this, ConversionService::class.java).apply {
                                action = ConversionService.ACTION_START
                                putExtra(ConversionService.EXTRA_FILE_NAME, fileName)
                            }
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startForegroundService(intent)
                            } else {
                                startService(intent)
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            Log.w("MainActivity", "startService failed", e)
                            result.error("start_failed", e.message, null)
                        }
                    }
                    "updateProgress" -> {
                        val percent = call.argument<Int>("percent") ?: 0
                        val speedText = call.argument<String>("speedText") ?: ""
                        val title = call.argument<String>("title")
                        if (!ConversionService.isRunning) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        try {
                            startService(Intent(this, ConversionService::class.java).apply {
                                action = ConversionService.ACTION_UPDATE_PROGRESS
                                putExtra(ConversionService.EXTRA_PERCENT, percent)
                                putExtra(ConversionService.EXTRA_SPEED_TEXT, speedText)
                                if (title != null) putExtra(ConversionService.EXTRA_FILE_NAME, title)
                            })
                        } catch (e: Exception) {
                            Log.w("MainActivity", "updateProgress failed", e)
                        }
                        result.success(null)
                    }
                    "stopService" -> {
                        // 直接用系统 stopService() 停止：不会把已死的服务重新拉起，也不触发后台启动限制。
                        try {
                            applicationContext.stopService(
                                Intent(applicationContext, ConversionService::class.java)
                            )
                        } catch (e: Exception) {
                            Log.w("MainActivity", "stopService failed", e)
                        }
                        result.success(null)
                    }
                    "showCompletion" -> {
                        if (ConversionService.isRunning) {
                            try {
                                startService(Intent(this, ConversionService::class.java).apply {
                                    action = ConversionService.ACTION_COMPLETE
                                    putExtra(ConversionService.EXTRA_FILE_NAME, call.argument<String>("fileName") ?: "")
                                })
                            } catch (e: Exception) {
                                applicationContext.stopService(
                                    Intent(applicationContext, ConversionService::class.java)
                                )
                            }
                        }
                        result.success(null)
                    }
                    "hasHardwareHevcEncoder" -> runBackground(result) { hasHardwareMime("video/hevc") }
                    "hasHardwareEncoder" -> {
                        val mime = call.argument<String>("mime") ?: "video/hevc"
                        runBackground(result) { hasHardwareMime(mime) }
                    }
                    "getDeviceCapabilities" -> runBackground(result) { queryDeviceCapabilities() }
                    "getDeviceInfo" -> result.success(deviceInfoMap())
                    "completionFeedback" -> {
                        val vibrate = call.argument<Boolean>("vibrate") ?: false
                        val sound = call.argument<Boolean>("sound") ?: false
                        triggerCompletionFeedback(vibrate, sound)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        val galleryChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GALLERY_CHANNEL)
        sharedVideoChannel = galleryChannel
        originalVideoPicker.onCopyProgress = { fraction ->
            galleryChannel.invokeMethod("pickProgress", fraction)
        }
        galleryChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "viewSavedVideo" -> result.success(
                    viewSavedMedia(call.argument<String>("displayName") ?: "", video = true)
                )
                "viewSavedAudio" -> result.success(
                    viewSavedMedia(call.argument<String>("displayName") ?: "", video = false)
                )
                "saveVideo" -> saveMedia(call, result, video = true)
                "saveAudio" -> saveMedia(call, result, video = false)
                "exportLogText" -> exportLogText(call, result)
                "openFile" -> result.success(
                    openSavedUri(
                        call.argument<String>("uri") ?: "",
                        call.argument<String>("mime") ?: "*/*",
                    )
                )
                "describeFolder" -> result.success(
                    originalVideoPicker.describeFolder(call.argument<String>("uri"))
                )
                "pickVideos" -> originalVideoPicker.pickVideos(result)
                "pickOutputFolder" -> originalVideoPicker.pickOutputFolder(result)
                "saveToFolder" -> originalVideoPicker.saveToFolder(
                    call.argument<String>("folder"),
                    call.argument<String>("path"),
                    call.argument<String>("displayName"),
                    call.argument<String>("mimeType"),
                    result,
                )
                "releaseFolderAccess" -> {
                    originalVideoPicker.releaseFolderAccess(call.argument<String>("folder"))
                    result.success(null)
                }
                "hasSharedVideo" -> result.success(pendingSharedVideo != null)
                "takeSharedVideo" -> {
                    val uri = pendingSharedVideo
                    pendingSharedVideo = null
                    if (uri == null) {
                        result.success(null)
                    } else {
                        originalVideoPicker.resolveInBackground(uri, result)
                    }
                }
                "discardSharedVideo" -> {
                    pendingSharedVideo = null
                    result.success(null)
                }
                "trashOriginals" ->
                    originalVideoPicker.trashOriginals(call.argument<List<String>>("uris"), result)
                "fileSize" -> result.success(
                    fileSizeOf(call.argument<String>("source"))
                )
                "copyVideoToCache" -> originalVideoPicker.copyInBackground(
                    call.argument<String>("uri"), result
                )
                "describeDevice" -> result.success(originalVideoPicker.describeDevice())
                "releaseVideoAccess" -> {
                    originalVideoPicker.releaseAccess(
                        call.argument<List<String>>("keep") ?: emptyList()
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_BARS_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSystemBars" -> {
                        val color = call.argument<Number>("color")?.toInt()
                        val isDark = call.argument<Boolean>("isDark")
                        if (color == null || isDark == null) {
                            result.error("invalid_args", "color und isDark erforderlich", null)
                        } else {
                            systemBarsColor = color
                            systemBarsDark = isDark
                            applySystemBarStyle()
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SUBTITLES_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "decodeLegacyText" -> result.success(
                        decodeLegacyText(
                            call.argument<ByteArray>("bytes"),
                            call.argument<String>("charset"),
                        ),
                    )
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LANGUAGES_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "displayNames" -> result.success(
                        LanguageNames.resolve(
                            call.argument<List<String>>("codes") ?: emptyList(),
                            call.argument<String>("locale") ?: "",
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
    }

    /// 读取源文件大小（字节）：本地路径直接取长度，content:// 通过 ContentResolver 查询。
    private fun fileSizeOf(source: String?): Long? {
        if (source.isNullOrEmpty()) return null
        return try {
            if (source.startsWith("content://")) {
                val uri = Uri.parse(source)
                var size: Long? = null
                contentResolver.query(
                    uri, arrayOf(OpenableColumns.SIZE), null, null, null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (index >= 0 && !cursor.isNull(index)) size = cursor.getLong(index)
                    }
                }
                if (size != null && size!! > 0) return size
                contentResolver.openAssetFileDescriptor(uri, "r")?.use { fd ->
                    val length = fd.length
                    if (length > 0) return length
                }
                size
            } else {
                val file = File(source)
                if (file.exists()) file.length() else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun runBackground(result: MethodChannel.Result, work: () -> Any?) {
        Thread {
            val value = try {
                work()
            } catch (e: Exception) {
                Log.w("MainActivity", "Background task failed", e)
                null
            }
            runOnUiThread { result.success(value) }
        }.start()
    }

    private fun mimeForExt(name: String, video: Boolean): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            ?: (if (video) "video/*" else "audio/*")
    }

    /** 优先保存到用户自定义 SAF 输出文件夹，失败时安全回退到系统 MediaStore 相册/音乐库。 */
    private fun saveMedia(call: MethodCall, result: MethodChannel.Result, video: Boolean) {
        val path = call.argument<String>("path")
        if (path.isNullOrBlank()) {
            result.error("invalid_args", "path erforderlich", null)
            return
        }
        val customName = call.argument<String>("displayName")
        val displayName = if (!customName.isNullOrBlank()) customName else File(path).name
        val folderUri = call.argument<String>("folderTreeUri")
        Thread {
            var savedLocation: String? = null
            try {
                if (!folderUri.isNullOrBlank()) {
                    try {
                        savedLocation = originalVideoPicker.saveToFolderSync(
                            folderUri, path, displayName, mimeForExt(displayName, video)
                        )
                    } catch (e: Exception) {
                        Log.w("MainActivity", "Custom folder save failed, fallback to MediaStore", e)
                    }
                }
                if (savedLocation == null) {
                    if (video) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            savedLocation = VideoGallerySaver.save(
                                applicationContext, path, GALLERY_ALBUM, displayName
                            ).toString()
                        }
                    } else {
                        savedLocation = VideoGallerySaver.saveAudio(
                            applicationContext, path, displayName, AUDIO_ALBUM
                        )
                    }
                }
            } catch (e: Exception) {
                Log.w("MainActivity", "saveMedia failed", e)
            }
            val finalLoc = savedLocation
            runOnUiThread {
                if (finalLoc != null) {
                    result.success(finalLoc)
                } else {
                    // false 通知 Dart 使用 Gal 回退（仅视频、API<29、无自定义文件夹）
                    result.success(false)
                }
            }
        }.start()
    }

    private fun openSavedUri(uriStr: String, mime: String): Boolean {
        return try {
            val targetUri: Uri = when {
                uriStr.startsWith("content://") || uriStr.startsWith("file://") -> Uri.parse(uriStr)
                else -> FileProvider.getUriForFile(this, "$packageName.fileProvider", File(uriStr))
            }
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(targetUri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: Exception) {
            Log.w("MainActivity", "openFile failed", e)
            false
        }
    }

    private fun viewSavedMedia(displayName: String, video: Boolean): Boolean {
        if (displayName.isBlank()) return false
        return try {
            val isQ = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
            val collection = when {
                video && isQ -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
                video -> MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                isQ -> MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
                else -> MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            }
            val dot = displayName.lastIndexOf('.')
            val stem = if (dot > 0) displayName.substring(0, dot) else displayName
            val extension = if (dot > 0) displayName.substring(dot) else ""
            val namePattern = likeEscape(stem) + "%" + likeEscape(extension)
            val folderPart = if (video) GALLERY_ALBUM else AUDIO_ALBUM
            val selection: String
            val selectionArgs: Array<String>
            if (isQ) {
                selection = "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? ESCAPE '\\' " +
                    "AND ${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
                selectionArgs = arrayOf(namePattern, "%/$folderPart/%")
            } else {
                selection = "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ? ESCAPE '\\'"
                selectionArgs = arrayOf(namePattern)
            }
            val sortOrder = "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC"
            val uri = contentResolver.query(
                collection, arrayOf(MediaStore.MediaColumns._ID), selection, selectionArgs, sortOrder
            )?.use { c ->
                if (c.moveToFirst()) {
                    ContentUris.withAppendedId(collection, c.getLong(0))
                } else null
            } ?: return false
            openSavedUri(uri.toString(), if (video) "video/*" else "audio/*")
        } catch (e: Exception) {
            Log.w("MainActivity", "viewSavedMedia failed", e)
            false
        }
    }

    private fun triggerCompletionFeedback(vibrate: Boolean, sound: Boolean) {
        if (vibrate) {
            try {
                val vibrator: Vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    (getSystemService(VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    getSystemService(VIBRATOR_SERVICE) as Vibrator
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator.vibrate(VibrationEffect.createOneShot(180, VibrationEffect.DEFAULT_AMPLITUDE))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator.vibrate(180)
                }
            } catch (e: Exception) {
                Log.w("MainActivity", "vibrate failed", e)
            }
        }
        if (sound) {
            try {
                val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                RingtoneManager.getRingtone(applicationContext, uri)?.play()
            } catch (e: Exception) {
                Log.w("MainActivity", "ringtone failed", e)
            }
        }
    }

    private fun decodeLegacyText(bytes: ByteArray?, charsetName: String?): String? {
        if (bytes == null || charsetName == null) return null
        return try {
            String(bytes, Charset.forName(charsetName))
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    private fun hasHardwareMime(mime: String): Boolean = try {
        val all = (MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.asList() +
            MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.asList())
        all.any { info ->
            val isTargetEncoder = info.isEncoder &&
                info.supportedTypes.any { it.equals(mime, ignoreCase = true) }
            val isHardware = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                info.isHardwareAccelerated
            } else {
                val name = info.name.lowercase()
                !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
            }
            isTargetEncoder && isHardware
        }
    } catch (e: Exception) {
        false
    }

    /** Device Capabilities 页数据：H.264/H.265/AV1 硬件编码汇总 + 全部视频编码器明细。 */
    private fun queryDeviceCapabilities(): Map<String, Any?> {
        val items = mutableListOf<Map<String, Any?>>()
        try {
            val infos = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos
            val seen = HashSet<String>()
            for (info in infos) {
                if (!info.isEncoder || !seen.add(info.name)) continue
                val mime = info.supportedTypes.firstOrNull { it.startsWith("video/") } ?: continue
                val hardware = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    info.isHardwareAccelerated
                } else {
                    val n = info.name.lowercase()
                    !n.startsWith("omx.google.") && !n.startsWith("c2.android.")
                }
                val label = when (mime.lowercase()) {
                    "video/avc" -> "H.264 / AVC"
                    "video/hevc" -> "H.265 / HEVC"
                    "video/av01" -> "AV1"
                    else -> mime
                }
                var maxW = 0
                var maxH = 0
                try {
                    val vc = info.getCapabilitiesForType(mime).videoCapabilities
                    if (vc != null) {
                        maxW = vc.supportedWidths.upper
                        maxH = vc.supportedHeights.upper
                    }
                } catch (e: Exception) {
                    // 部分厂商编码器不暴露尺寸范围，保留 0，UI 显示未知。
                }
                items.add(
                    mapOf(
                        "label" to label,
                        "name" to info.name,
                        "mime" to mime,
                        "hardware" to hardware,
                        "maxWidth" to maxW,
                        "maxHeight" to maxH,
                    )
                )
            }
        } catch (e: Exception) {
            Log.w("MainActivity", "queryDeviceCapabilities failed", e)
        }
        val sorted = items.sortedByDescending { it["hardware"] as Boolean }
        val h264 = sorted.any { it["mime"] == "video/avc" && it["hardware"] == true }
        val h265 = sorted.any { it["mime"] == "video/hevc" && it["hardware"] == true }
        val av1 = sorted.any { it["mime"] == "video/av01" && it["hardware"] == true }
        return mapOf(
            "summary" to mapOf("h264" to h264, "h265" to h265, "av1" to av1),
            "encoders" to sorted,
        )
    }

    private fun likeEscape(value: String): String =
        value.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

    private fun deviceInfoMap(): Map<String, Any?> = mapOf(
        "brand" to Build.BRAND,
        "manufacturer" to Build.MANUFACTURER,
        "model" to Build.MODEL,
        "device" to Build.DEVICE,
        "androidRelease" to Build.VERSION.RELEASE,
        "sdkInt" to Build.VERSION.SDK_INT,
        "abis" to Build.SUPPORTED_ABIS.joinToString(", "),
    )

    /**
     * 导出日志 TXT：优先写入用户自定义 SAF 输出目录；未设置（或 SAF 写入失败）时写入
     * 默认视频输出目录 Movies/VidCraft（部分机型不允许 text/plain 进 Movies 时回退 Download/VidCraft）。
     */
    private fun exportLogText(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val displayName = call.argument<String>("displayName")
        if (path.isNullOrBlank() || displayName.isNullOrBlank()) {
            result.error("invalid_args", "path/displayName fehlt", null)
            return
        }
        val folderUri = call.argument<String>("folderTreeUri")
        Thread {
            var mapResult: Map<String, Any?>? = null
            var err: Exception? = null
            try {
                if (!folderUri.isNullOrBlank()) {
                    try {
                        val saved = originalVideoPicker.saveToFolderSync(
                            folderUri, path, displayName, "text/plain"
                        )
                        mapResult = mapOf(
                            "uri" to saved,
                            "folderLabel" to (originalVideoPicker.describeFolder(folderUri) ?: folderUri),
                            "isCustom" to true,
                        )
                    } catch (e: Exception) {
                        Log.w("MainActivity", "exportLogText custom folder failed, fallback", e)
                    }
                }
                if (mapResult == null) {
                    val source = File(path)
                    val safeName = displayName.replace(Regex("[\\u0000-\\u001f/\"\\\\:*?<>|]"), "_")
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        // 1) 默认视频目录 Movies/VidCraft（通过 MediaStore.Files 写 text/plain）
                        var written: Pair<String, String>? = tryInsertTextToMediaStore(
                            source, safeName,
                            MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                            "${Environment.DIRECTORY_MOVIES}/$GALLERY_ALBUM",
                        )
                        // 2) 回退公共下载目录 Download/VidCraft
                        if (written == null) {
                            written = tryInsertTextToMediaStore(
                                source, safeName,
                                MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                                "${Environment.DIRECTORY_DOWNLOADS}/$GALLERY_ALBUM",
                            )
                        }
                        if (written != null) {
                            mapResult = mapOf(
                                "uri" to written.first,
                                "folderLabel" to written.second,
                                "isCustom" to false,
                            )
                        }
                    } else {
                        val dir = File(
                            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES),
                            GALLERY_ALBUM
                        )
                        try {
                            dir.mkdirs()
                            var target = File(dir, safeName)
                            var counter = 1
                            val stem = safeName.substringBeforeLast('.')
                            while (target.exists()) {
                                target = File(dir, "$stem (${counter++}).txt")
                            }
                            source.inputStream().use { input ->
                                target.outputStream().use { out -> input.copyTo(out, 65536) }
                            }
                            mapResult = mapOf(
                                "uri" to target.absolutePath,
                                "folderLabel" to "Movies/$GALLERY_ALBUM",
                                "isCustom" to false,
                            )
                        } catch (e: Exception) {
                            Log.w("MainActivity", "Movies write failed", e)
                        }
                    }
                    if (mapResult == null) {
                        // 最后兜底：应用专属外部目录，保证日志绝不丢失。
                        val fallbackDir = getExternalFilesDir(Environment.DIRECTORY_DOCUMENTS) ?: filesDir
                        val target = File(fallbackDir, safeName)
                        source.inputStream().use { input ->
                            target.outputStream().use { out -> input.copyTo(out, 65536) }
                        }
                        mapResult = mapOf(
                            "uri" to target.absolutePath,
                            "folderLabel" to target.parent,
                            "isCustom" to false,
                        )
                    }
                }
            } catch (e: Exception) {
                err = e
                Log.w("MainActivity", "exportLogText failed", e)
            }
            runOnUiThread {
                if (mapResult != null) result.success(mapResult)
                else result.error("save_failed", err?.message ?: "Log-Export fehlgeschlagen", null)
            }
        }.start()
    }

    private fun tryInsertTextToMediaStore(
        source: File,
        displayName: String,
        collection: Uri,
        relativePath: String,
    ): Pair<String, String>? {
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.MediaColumns.MIME_TYPE, "text/plain")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        var uri: Uri? = null
        return try {
            uri = resolver.insert(collection, values) ?: return null
            val out = resolver.openOutputStream(uri) ?: throw java.io.IOException("Kein OutputStream")
            out.use { output -> source.inputStream().use { input -> input.copyTo(output, 65536) } }
            resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
            Pair(uri.toString(), relativePath)
        } catch (e: Exception) {
            Log.w("MainActivity", "MediaStore text insert failed at $relativePath", e)
            try {
                if (uri != null) resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            null
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun applySystemBarStyle() {
        val isDark = systemBarsDark ?: isSystemInDarkMode()
        val barColor = systemBarsColor ?: if (isDark) Color.BLACK else Color.WHITE
        window.statusBarColor = barColor
        val insetsController = WindowInsetsControllerCompat(window, window.decorView)
        insetsController.isAppearanceLightStatusBars = !isDark
        var flags = window.decorView.systemUiVisibility
        flags = setFlag(flags, View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR, !isDark)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            window.navigationBarColor = barColor
            insetsController.isAppearanceLightNavigationBars = !isDark
            flags = setFlag(flags, View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR, !isDark)
        }
        window.decorView.systemUiVisibility = flags
    }

    private fun setFlag(flags: Int, flag: Int, enabled: Boolean): Int =
        if (enabled) flags or flag else flags and flag.inv()

    private fun isSystemInDarkMode(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
}

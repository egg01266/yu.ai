package io.github.egg012ks.yu.ai

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "yu.ai/channel"

    private var channel: MethodChannel? = null
    private var pendingConvId: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // 冷启动：从通知点进来时把会话 id 先存下，等 Flutter 侧来取。
        pendingConvId = MessageNotifier.convIdOf(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val convId = MessageNotifier.convIdOf(intent)
        if (convId.isNotEmpty()) {
            MessageNotifier.clearConversation(applicationContext, convId)
            deliverConversation(convId)
        }
    }

    /// 把「要看哪个会话」交给 Flutter；通道还没建好就先记着。
    private fun deliverConversation(convId: String) {
        val ch = channel
        if (ch == null) {
            pendingConvId = convId
            return
        }
        Handler(Looper.getMainLooper()).post {
            ch.invokeMethod("openConversation", mapOf("conv_id" to convId))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = methodChannel
        methodChannel
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrEmpty()) {
                            result.error("BAD_URL", "url 为空", null)
                        } else {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        }
                    }
                    "showToast" -> {
                        val message = call.argument<String>("message").orEmpty()
                        Handler(Looper.getMainLooper()).post {
                            Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
                        }
                        result.success(true)
                    }
                    // 回复还没写完时按返回键：收起到桌面，但进程和连接都留着。
                    "moveToBack" -> {
                        Handler(Looper.getMainLooper()).post { moveTaskToBack(true) }
                        result.success(true)
                    }
                    // 附件落到系统「下载」目录：Android 10+ 走 MediaStore，老系统直接写公共目录。
                    "saveToDownloads" -> {
                        val path = call.argument<String>("path")
                        val name = call.argument<String>("fileName") ?: "file"
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        if (path.isNullOrEmpty()) {
                            result.error("BAD_PATH", "path 为空", null)
                        } else {
                            Thread {
                                try {
                                    val where = saveToDownloads(path, name, mime)
                                    Handler(Looper.getMainLooper()).post { result.success(where) }
                                } catch (e: Exception) {
                                    Handler(Looper.getMainLooper()).post {
                                        result.error("SAVE_FAILED", e.message ?: "保存失败", null)
                                    }
                                }
                            }.start()
                        }
                    }
                    // 用系统里注册了这类文件的 App 打开（视频播放器、PDF 阅读器等）。
                    "openFile" -> {
                        val path = call.argument<String>("path")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (path.isNullOrEmpty()) {
                            result.error("BAD_PATH", "path 为空", null)
                        } else {
                            try {
                                result.success(openLocalFile(path, mime))
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", e.message ?: "打开失败", null)
                            }
                        }
                    }
                    // 通知栏常驻：登录后开，退出登录关。
                    "keepAliveStart" -> {
                        KeepAliveService.start(applicationContext)
                        result.success(true)
                    }
                    "keepAliveStop" -> {
                        KeepAliveService.stop(applicationContext)
                        result.success(true)
                    }
                    "keepAliveStatus" -> {
                        KeepAliveService.setStatus(
                            applicationContext,
                            call.argument<String>("text").orEmpty(),
                        )
                        result.success(true)
                    }
                    // 通知权限（Android 13+ 需要运行时申请）。
                    "notificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val granted = checkSelfPermission(
                                android.Manifest.permission.POST_NOTIFICATIONS
                            ) == android.content.pm.PackageManager.PERMISSION_GRANTED
                            if (!granted) {
                                requestPermissions(
                                    arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),
                                    9001,
                                )
                            }
                            result.success(granted)
                        } else {
                            result.success(true)
                        }
                    }
                    // 新消息通知：同一会话重复调用会顶替旧通知并累计条数。
                    "messageNotify" -> {
                        val convId = call.argument<String>("conv_id").orEmpty()
                        val title = call.argument<String>("title").orEmpty()
                        val body = call.argument<String>("body").orEmpty()
                        MessageNotifier.show(applicationContext, convId, title, body)
                        result.success(true)
                    }
                    "clearConversationNotify" -> {
                        MessageNotifier.clearConversation(
                            applicationContext,
                            call.argument<String>("conv_id").orEmpty(),
                        )
                        result.success(true)
                    }
                    "clearAllNotify" -> {
                        MessageNotifier.clearAll(applicationContext)
                        result.success(true)
                    }
                    // 冷启动时从通知进来：Flutter 侧取一次待打开的会话。
                    "takePendingConversation" -> {
                        val conv = pendingConvId.orEmpty()
                        pendingConvId = null
                        result.success(conv)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun saveToDownloads(srcPath: String, displayName: String, mime: String): String {
        val src = File(srcPath)
        if (!src.exists()) throw IllegalStateException("文件不存在")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, displayName)
                put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法创建下载文件")
            resolver.openOutputStream(uri)?.use { out ->
                src.inputStream().use { it.copyTo(out) }
            } ?: throw IllegalStateException("无法写入下载文件")
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return "下载/$displayName"
        }

        @Suppress("DEPRECATION")
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        if (!dir.exists()) dir.mkdirs()
        val dst = File(dir, displayName)
        src.copyTo(dst, overwrite = true)
        MediaScannerConnection.scanFile(
            applicationContext,
            arrayOf(dst.absolutePath),
            arrayOf(mime),
            null,
        )
        return dst.absolutePath
    }

    private fun openLocalFile(path: String, mime: String): Boolean {
        val file = File(path)
        if (!file.exists()) throw IllegalStateException("文件不存在")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime.ifEmpty { "*/*" })
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return true
    }
}

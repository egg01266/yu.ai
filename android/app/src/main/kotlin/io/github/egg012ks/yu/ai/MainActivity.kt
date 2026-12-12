package io.github.egg012ks.yu.ai

import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "yu.ai/channel"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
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
                    else -> result.notImplemented()
                }
            }
    }
}

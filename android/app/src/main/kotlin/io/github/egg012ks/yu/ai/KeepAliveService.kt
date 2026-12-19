package io.github.egg012ks.yu.ai

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder

/**
 * 通知栏常驻：把进程优先级抬起来，切后台后 socket 不容易被系统回收。
 * 通知是 IMPORTANCE_MIN，不响不亮、默认折叠，不影响用户；
 * 文案会跟着连接状态变（已连接 / 正在重连）。
 */
class KeepAliveService : Service() {
    companion object {
        private const val CHANNEL_ID = "yu_ai_keepalive"
        private const val NOTIFICATION_ID = 4301
        private const val ACTION_START = "io.github.egg012ks.yu.ai.KEEPALIVE_START"
        private const val ACTION_STOP = "io.github.egg012ks.yu.ai.KEEPALIVE_STOP"

        @Volatile private var running = false
        @Volatile private var statusText = "新消息会及时提醒你"

        fun start(context: Context) {
            val intent = Intent(context, KeepAliveService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.startService(
                Intent(context, KeepAliveService::class.java).setAction(ACTION_STOP)
            )
        }

        /// 让常驻通知跟着连接状态变；服务没跑就只记下文案。
        fun setStatus(context: Context, text: String) {
            if (text.isBlank() || text == statusText) return
            statusText = text
            if (!running) return
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(NOTIFICATION_ID, build(context, statusText))
        }

        fun build(context: Context, text: String): Notification {
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "后台保持在线",
                    NotificationManager.IMPORTANCE_MIN
                ).apply {
                    description = "保持消息连接，切到后台也能及时收到新消息"
                    setShowBadge(false)
                    enableLights(false)
                    enableVibration(false)
                }
                manager.createNotificationChannel(channel)
            }

            val open = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            return builder
                .setContentTitle("OctChat Plus 正在保持连接")
                .setContentText(text)
                .setSmallIcon(android.R.drawable.stat_notify_chat)
                .setContentIntent(open)
                .setOngoing(true)
                .setShowWhen(false)
                .setPriority(Notification.PRIORITY_MIN)
                .build()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            running = false
            stopForeground(true)
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        startForeground(NOTIFICATION_ID, build(applicationContext, statusText))
        // 被系统杀掉后自动拉起，保证常驻。
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }
}

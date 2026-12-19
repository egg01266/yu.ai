package io.github.egg012ks.yu.ai

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * 新消息本地通知。
 *
 * 一个会话一个通知 id：后到的消息顶替前一条（同会话合并），
 * 但会记条数，副标题显示「N 条新消息」。点通知带着 conv_id 回到 App，
 * 由 Flutter 侧直接打开对应会话。
 */
object MessageNotifier {
    private const val CHANNEL_ID = "octchat_messages"
    private const val GROUP_KEY = "octchat.messages"
    private const val SUMMARY_ID = 4400
    private const val EXTRA_CONV = "ocr_conv_id"

    private val counts = HashMap<String, Int>()

    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "新消息",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "收到私聊或群聊消息时提醒"
            enableLights(true)
            enableVibration(true)
            setShowBadge(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun show(context: Context, convId: String, title: String, body: String) {
        if (convId.isEmpty()) return
        ensureChannel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val count = (counts[convId] ?: 0) + 1
        counts[convId] = count

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
        }

        val open = PendingIntent.getActivity(
            context,
            convId.hashCode(),
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_CONV, convId)
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = builder
            .setContentTitle(title.ifEmpty { "OctChat Plus" })
            .setContentText(body)
            .setSmallIcon(android.R.drawable.stat_notify_chat)
            .setContentIntent(open)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .setOnlyAlertOnce(false)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setGroup(GROUP_KEY)
            .apply {
                if (count > 1) setSubText("$count 条新消息")
            }
            .build()

        manager.notify(convId.hashCode(), notification)

        // 分组摘要：让通知栏折叠成一条「OctChat Plus · N 个会话」。
        val total = counts.values.sum()
        if (counts.size > 1) {
            val summaryBuilder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val summary = summaryBuilder
                .setContentTitle("OctChat Plus")
                .setContentText("${counts.size} 个会话，$total 条新消息")
                .setSmallIcon(android.R.drawable.stat_notify_chat)
                .setGroup(GROUP_KEY)
                .setGroupSummary(true)
                .setAutoCancel(true)
                .apply {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        @Suppress("DEPRECATION")
                        setPriority(Notification.PRIORITY_HIGH)
                    }
                }
                .build()
            manager.notify(SUMMARY_ID, summary)
        }
    }

    fun clearConversation(context: Context, convId: String) {
        if (convId.isEmpty()) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(convId.hashCode())
        counts.remove(convId)
        if (counts.isEmpty()) manager.cancel(SUMMARY_ID)
    }

    fun clearAll(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for (id in counts.keys.map { it.hashCode() }) {
            manager.cancel(id)
        }
        counts.clear()
        manager.cancel(SUMMARY_ID)
    }

    fun convIdOf(intent: Intent?): String =
        intent?.getStringExtra(EXTRA_CONV).orEmpty()
}

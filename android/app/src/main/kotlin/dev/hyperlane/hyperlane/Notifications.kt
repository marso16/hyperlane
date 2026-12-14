package dev.hyperlane.hyperlane

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/** Hyperlane's notification channels and the notifications posted on them. */
object Notifications {
    const val CHANNEL_TRANSFERS = "transfers"
    const val CHANNEL_INCOMING = "incoming"
    const val CHANNEL_FINISHED = "finished"

    const val ID_ONGOING = 1
    const val ID_INCOMING = 2
    const val ID_FINISHED = 3

    fun createChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannels(
            listOf(
                NotificationChannel(
                    CHANNEL_TRANSFERS,
                    "Transfers in progress",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { description = "Progress of files being sent or received." },
                NotificationChannel(
                    CHANNEL_INCOMING,
                    "Incoming files",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply { description = "A nearby device wants to send you files." },
                NotificationChannel(
                    CHANNEL_FINISHED,
                    "Finished transfers",
                    NotificationManager.IMPORTANCE_DEFAULT,
                ).apply { description = "A transfer finished while Hyperlane was in the background." },
            ),
        )
    }

    /** Opens (or returns to) the app. */
    private fun openApp(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun base(context: Context, channel: String, title: String, text: String) =
        NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_stat_hyperlane)
            .setColor(ContextCompat.getColor(context, R.color.hl_amber))
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp(context))

    /** The ongoing notification of the foreground service. [progress] is 0..1000, or -1 if unknown. */
    fun ongoing(context: Context, title: String, text: String, progress: Int): Notification =
        base(context, CHANNEL_TRANSFERS, title, text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setProgress(1000, progress.coerceIn(0, 1000), progress < 0)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()

    fun updateOngoing(context: Context, title: String, text: String, progress: Int) =
        post(context, ID_ONGOING, ongoing(context, title, text, progress))

    fun showIncoming(context: Context, title: String, text: String) =
        post(
            context,
            ID_INCOMING,
            base(context, CHANNEL_INCOMING, title, text)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setAutoCancel(true)
                .build(),
        )

    fun showFinished(context: Context, title: String, text: String) =
        post(
            context,
            ID_FINISHED,
            base(context, CHANNEL_FINISHED, title, text).setAutoCancel(true).build(),
        )

    fun cancel(context: Context, id: Int) = NotificationManagerCompat.from(context).cancel(id)

    fun canPost(context: Context) = NotificationManagerCompat.from(context).areNotificationsEnabled()

    private fun post(context: Context, id: Int, notification: Notification) {
        if (!canPost(context)) return
        try {
            NotificationManagerCompat.from(context).notify(id, notification)
        } catch (e: SecurityException) {
            // Permission withdrawn in the meantime: nothing to show.
        }
    }
}

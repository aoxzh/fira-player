// SPDX-License-Identifier: MPL-2.0
package dev.fira.fira_player

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap

/**
 * Posts and manages low-importance Android OS notifications for offline
 * downloads over MethodChannel `dev.fira.player/download_notifications`.
 *
 * Uses `R.drawable.ic_stat_fira_player`, checks `POST_NOTIFICATIONS` on
 * Android 13+ (API 33+), and degrades gracefully returning `false` when
 * permission is denied rather than throwing `SecurityException`.
 */
class FiraDownloadNotificationPlugin(
    context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "dev.fira.player/download_notifications"
        const val NOTIFICATION_CHANNEL_ID = "fira_offline_downloads"
        private const val NOTIFICATION_CHANNEL_NAME = "Offline Downloads"
        private const val DEFAULT_NOTIFICATION_ID = 9420
    }

    private val appContext: Context = context.applicationContext
    private val postedIds: MutableSet<Int> = ConcurrentHashMap.newKeySet()
    private val ongoingIds: MutableSet<Int> = ConcurrentHashMap.newKeySet()

    @Volatile
    private var channelCreated: Boolean = false

    @Volatile
    private var disposed: Boolean = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(false)
            return
        }
        when (call.method) {
            "showProgress" -> {
                val id = call.argument<Number>("id")?.toInt() ?: DEFAULT_NOTIFICATION_ID
                val title = call.argument<String>("title")?.trim().takeUnless { it.isNullOrEmpty() }
                    ?: "Downloading"
                val subtitle = call.argument<String>("subtitle")?.trim().takeUnless { it.isNullOrEmpty() }
                val progress = (call.argument<Number>("progress")?.toInt() ?: 0).coerceIn(0, 100)
                val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                val activeCount = (call.argument<Number>("activeCount")?.toInt() ?: 1).coerceAtLeast(1)
                result.success(showProgress(id, title, subtitle, progress, indeterminate, activeCount))
            }

            "showComplete" -> {
                val id = call.argument<Number>("id")?.toInt() ?: DEFAULT_NOTIFICATION_ID
                val title = call.argument<String>("title")?.trim().takeUnless { it.isNullOrEmpty() }
                    ?: "Download complete"
                val subtitle = call.argument<String>("subtitle")?.trim().takeUnless { it.isNullOrEmpty() }
                result.success(showStatus(id, title, subtitle, NotificationCompat.CATEGORY_STATUS))
            }

            "showFailed" -> {
                val id = call.argument<Number>("id")?.toInt() ?: DEFAULT_NOTIFICATION_ID
                val title = call.argument<String>("title")?.trim().takeUnless { it.isNullOrEmpty() }
                    ?: "Download failed"
                val subtitle = call.argument<String>("subtitle")?.trim().takeUnless { it.isNullOrEmpty() }
                result.success(showStatus(id, title, subtitle, NotificationCompat.CATEGORY_ERROR))
            }

            "cancel" -> {
                val id = call.argument<Number>("id")?.toInt() ?: DEFAULT_NOTIFICATION_ID
                result.success(cancel(id))
            }

            "cancelAll" -> result.success(cancelAll())

            else -> result.notImplemented()
        }
    }

    fun dispose(cancelOngoing: Boolean = false) {
        disposed = true
        if (cancelOngoing) {
            val manager = notificationManager()
            val active = ongoingIds.toList()
            for (id in active) {
                try {
                    manager?.cancel(id)
                } catch (_: Throwable) {
                }
            }
        }
        ongoingIds.clear()
        postedIds.clear()
    }

    private fun notificationManager(): NotificationManager? = try {
        appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
    } catch (_: Throwable) {
        null
    }

    private fun ensureChannel(manager: NotificationManager) {
        if (channelCreated || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        synchronized(this) {
            if (channelCreated || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            try {
                val channel = NotificationChannel(
                    NOTIFICATION_CHANNEL_ID,
                    NOTIFICATION_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setShowBadge(false)
                    enableLights(false)
                    enableVibration(false)
                    setSound(null, null)
                }
                manager.createNotificationChannel(channel)
                channelCreated = true
            } catch (_: Throwable) {
            }
        }
    }

    private fun canPostNotifications(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = try {
                ContextCompat.checkSelfPermission(
                    appContext,
                    Manifest.permission.POST_NOTIFICATIONS,
                ) == PackageManager.PERMISSION_GRANTED
            } catch (_: Throwable) {
                false
            }
            if (!granted) return false
        }
        return true
    }

    private fun createLaunchPendingIntent(notificationId: Int): PendingIntent? = try {
        val intent = Intent(appContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        PendingIntent.getActivity(
            appContext,
            notificationId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    } catch (_: Throwable) {
        null
    }

    private fun showProgress(
        id: Int,
        title: String,
        subtitle: String?,
        progress: Int,
        indeterminate: Boolean,
        activeCount: Int,
    ): Boolean {
        if (!canPostNotifications()) return false
        val manager = notificationManager() ?: return false
        ensureChannel(manager)
        return try {
            val builder = NotificationCompat.Builder(appContext, NOTIFICATION_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_fira_player)
                .setContentTitle(title)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setAutoCancel(false)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setProgress(100, if (indeterminate) 0 else progress, indeterminate)
                .setContentIntent(createLaunchPendingIntent(id))
            if (subtitle != null) {
                builder.setContentText(subtitle)
            }
            if (activeCount > 1) {
                builder.setSubText("$activeCount")
            }
            manager.notify(id, builder.build())
            postedIds.add(id)
            ongoingIds.add(id)
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun showStatus(
        id: Int,
        title: String,
        subtitle: String?,
        category: String,
    ): Boolean {
        if (!canPostNotifications()) return false
        val manager = notificationManager() ?: return false
        ensureChannel(manager)
        return try {
            val builder = NotificationCompat.Builder(appContext, NOTIFICATION_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_fira_player)
                .setContentTitle(title)
                .setOngoing(false)
                .setOnlyAlertOnce(false)
                .setAutoCancel(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(category)
                .setProgress(0, 0, false)
                .setContentIntent(createLaunchPendingIntent(id))
            if (subtitle != null) {
                builder.setContentText(subtitle)
            }
            manager.notify(id, builder.build())
            postedIds.add(id)
            ongoingIds.remove(id)
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Throwable) {
            false
        }
    }

    private fun cancel(id: Int): Boolean {
        val manager = notificationManager() ?: return false
        return try {
            manager.cancel(id)
            postedIds.remove(id)
            ongoingIds.remove(id)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun cancelAll(): Boolean {
        val manager = notificationManager() ?: return false
        return try {
            val snapshot = postedIds.toList()
            for (id in snapshot) {
                manager.cancel(id)
            }
            postedIds.clear()
            ongoingIds.clear()
            true
        } catch (_: Throwable) {
            false
        }
    }
}

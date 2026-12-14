package org.mewx.wenku8_flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

internal data class CacheProgress(val tasks: Int, val completed: Int, val total: Int)

class OfflineCachePlugin : FlutterPlugin {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "org.mewx.wenku8/offline_cache_tasks").also { bridge ->
            OfflineCacheService.onExpired = { bridge.invokeMethod("expired", null) }
            bridge.setMethodCallHandler { call, result ->
                if (call.method != "update") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val progress = if (call.argument<Boolean>("active") == true) {
                    CacheProgress(
                        call.argument<Int>("count") ?: 1,
                        call.argument<Int>("completed") ?: 0,
                        call.argument<Int>("total") ?: 0,
                    )
                } else null
                try {
                    OfflineCacheService.update(context, progress, call.argument<Boolean>("foreground") == true)
                    result.success(null)
                } catch (_: IllegalStateException) {
                    result.error("cache_background_unavailable", "系统暂时无法启动后台缓存", null)
                } catch (_: SecurityException) {
                    result.error("cache_background_unavailable", "系统暂时无法启动后台缓存", null)
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        OfflineCacheService.onExpired = null
        OfflineCacheService.update(binding.applicationContext, null, false)
        channel?.setMethodCallHandler(null)
        channel = null
    }
}

/** Keeps the shared Flutter engine active during user-started cache transfers. */
class OfflineCacheService : Service() {
    companion object {
        private const val channelId = "reading_cache_downloads"
        private const val notificationId = 4471
        private var progress: CacheProgress? = null
        private var instance: OfflineCacheService? = null
        private var starting = false
        internal var onExpired: (() -> Unit)? = null

        internal fun update(context: Context, value: CacheProgress?, foreground: Boolean) {
            if (progress == value && instance != null) return
            progress = value
            val service = instance
            if (value == null) {
                if (service != null) {
                    instance = null
                    service.stopSelf()
                }
            } else if (service != null) {
                service.publish(value)
            } else if (foreground && !starting) {
                starting = true
                try {
                    ContextCompat.startForegroundService(context, Intent(context, OfflineCacheService::class.java))
                } catch (error: RuntimeException) {
                    starting = false
                    throw error
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        starting = false
        instance = this
        val value = progress
        val notice = notification(value ?: CacheProgress(1, 0, 0))
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(notificationId, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(notificationId, notice)
        }
        if (value == null) stopSelf(startId)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        onExpired?.invoke()
        stopSelf()
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun publish(value: CacheProgress) =
        getSystemService(NotificationManager::class.java).notify(notificationId, notification(value))

    private fun notification(value: CacheProgress): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(channelId, "缓存任务", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val launch = PendingIntent.getActivity(
            this, 0,
            Intent(this, ReaderActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val status = if (value.total > 0) {
            "已缓存 ${value.completed} / ${value.total} 章"
        } else {
            "${value.tasks} 项缓存任务"
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle("Reading 正在缓存")
            .setContentText(status)
            .setContentIntent(launch)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(value.total, value.completed, value.total == 0)
            .build()
    }
}

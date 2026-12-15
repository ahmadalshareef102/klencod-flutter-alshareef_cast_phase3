package com.alshareef.alshareef_cast

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * خدمة أمامية من نوع mediaProjection: شرط Android لاستمرار التقاط
 * الشاشة أثناء عمل التطبيق في الخلفية، وتُظهر للمستخدم إشعارًا
 * واضحًا مع زر إيقاف طوال مدة البث.
 */
class ScreenCaptureService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                ScreenCaptureManager.stop(
                    notify = true,
                    reason = "أوقفتَ التقاط الشاشة من الإشعار. " +
                        "اضغط «إعادة طلب إذن الشاشة» للمتابعة."
                )
                stopSelf()
            }
            ACTION_START -> {
                // الخدمة الأمامية أولًا، ثم MediaProjection (شرط Android 14).
                startForegroundWithNotification()
                val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
                val data: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(EXTRA_RESULT_DATA, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(EXTRA_RESULT_DATA)
                }
                val maxShortSide = intent.getIntExtra(EXTRA_MAX_SHORT_SIDE, 720)
                if (data == null) {
                    reportStart(false, "لم يصل إذن التقاط الشاشة إلى الخدمة.")
                    stopSelf()
                } else {
                    ScreenCaptureManager.start(
                        this, resultCode, data, maxShortSide
                    ) { ok, message ->
                        reportStart(ok, message)
                        if (!ok) stopSelf()
                    }
                }
            }
            else -> stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // أغلق المستخدم التطبيق من قائمة المهام: لا يستمر البث بعده.
        ScreenCaptureManager.stop(notify = true)
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (ScreenCaptureManager.isCapturing) {
            ScreenCaptureManager.stop(notify = true)
        }
        super.onDestroy()
    }

    private fun reportStart(ok: Boolean, message: String?) {
        val cb = startCallback
        startCallback = null
        cb?.invoke(ok, message)
    }

    private fun startForegroundWithNotification() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "بث الشاشة",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "يظهر أثناء بث شاشتك إلى الكمبيوتر"
            }
            nm.createNotificationChannel(channel)
        }

        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stop = PendingIntent.getService(
            this,
            1,
            Intent(this, ScreenCaptureService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("الشريف كاست يبث شاشتك")
            .setContentText("شاشة الهاتف تظهر الآن على الكمبيوتر المتصل")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(openApp)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(null, "إيقاف البث", stop).build()
            )
            .build()
    }

    companion object {
        const val ACTION_START = "com.alshareef.alshareef_cast.START_CAPTURE"
        const val ACTION_STOP = "com.alshareef.alshareef_cast.STOP_CAPTURE"
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_RESULT_DATA = "resultData"
        const val EXTRA_MAX_SHORT_SIDE = "maxShortSide"

        private const val CHANNEL_ID = "alshareef_cast_capture"
        private const val NOTIFICATION_ID = 4202

        /** نتيجة بدء الالتقاط تعود إلى MainActivity ثم إلى Dart. */
        var startCallback: ((Boolean, String?) -> Unit)? = null
    }
}

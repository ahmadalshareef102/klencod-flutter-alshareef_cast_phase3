package com.alshareef.alshareef_cast

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.SystemClock
import java.io.ByteArrayOutputStream
import kotlin.math.max

/** حالة الالتقاط المشتركة بين الخدمة و MainActivity (عملية واحدة). */
object CaptureState {
    @Volatile var active = false
    @Volatile var width = 0
    @Volatile var height = 0
    @Volatile var frames = 0L
    @Volatile var error: String? = null
    @Volatile var stoppedBySystem = false

    private val lock = Any()
    private var latest: Bitmap? = null

    fun reset() {
        active = false
        width = 0
        height = 0
        frames = 0L
        error = null
        stoppedBySystem = false
        synchronized(lock) {
            latest?.recycle()
            latest = null
        }
    }

    fun setLatest(b: Bitmap) {
        synchronized(lock) {
            latest?.recycle()
            latest = b
        }
    }

    /** آخر إطار مضغوطًا JPEG، أو null إن لم يصل إطار بعد. */
    fun jpeg(quality: Int): ByteArray? = synchronized(lock) {
        val b = latest ?: return null
        val out = ByteArrayOutputStream()
        b.compress(Bitmap.CompressFormat.JPEG, quality, out)
        out.toByteArray()
    }
}

/**
 * خدمة أمامية (foreground) من نوع mediaProjection.
 * تلتقط الشاشة عبر VirtualDisplay + ImageReader وتعدّ الإطارات وتحتفظ بآخر إطار.
 * ترميز الفيديو والإرسال (WebRTC) من مهام المرحلة 4.
 */
class CaptureService : Service() {
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var thread: HandlerThread? = null
    private var lastSnapshotMs = 0L

    @Volatile
    private var released = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        startInForeground()
        try {
            beginCapture(intent)
        } catch (e: Exception) {
            CaptureState.error = e.message ?: e.javaClass.simpleName
            CaptureState.active = false
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun beginCapture(intent: Intent) {
        release()
        released = false
        CaptureState.reset()

        val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, 0)
        val data = readProjectionIntent(intent)
            ?: throw IllegalStateException("لم يصل إذن التقاط الشاشة إلى الخدمة")
        val realW = intent.getIntExtra(EXTRA_WIDTH, 0)
        val realH = intent.getIntExtra(EXTRA_HEIGHT, 0)
        val dpi = intent.getIntExtra(EXTRA_DPI, 320)
        if (realW <= 0 || realH <= 0) {
            throw IllegalStateException("تعذر تحديد أبعاد الشاشة")
        }
        val (w, h) = scaledSize(realW, realH)

        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = mgr.getMediaProjection(resultCode, data)
            ?: throw IllegalStateException("رفض النظام إنشاء جلسة الالتقاط")
        projection = mp

        val t = HandlerThread("cast-capture").also { it.start() }
        thread = t
        val handler = Handler(t.looper)

        // Android 14+: يجب تسجيل callback قبل createVirtualDisplay.
        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                if (!released) {
                    CaptureState.stoppedBySystem = true
                    stopSelf()
                }
            }
        }, handler)

        val r = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        reader = r
        r.setOnImageAvailableListener({ rd -> onFrame(rd) }, handler)

        display = mp.createVirtualDisplay(
            "AlShareefCast",
            w,
            h,
            dpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            r.surface,
            null,
            handler
        ) ?: throw IllegalStateException("تعذر إنشاء شاشة افتراضية")

        CaptureState.width = w
        CaptureState.height = h
        CaptureState.active = true
    }

    private fun onFrame(rd: ImageReader) {
        val image = try {
            rd.acquireLatestImage()
        } catch (e: Exception) {
            null
        } ?: return
        try {
            CaptureState.frames = CaptureState.frames + 1
            val now = SystemClock.elapsedRealtime()
            if (now - lastSnapshotMs >= SNAPSHOT_INTERVAL_MS) {
                lastSnapshotMs = now
                val plane = image.planes[0]
                val pixelStride = plane.pixelStride
                val rowPadding = plane.rowStride - pixelStride * image.width
                val full = Bitmap.createBitmap(
                    image.width + rowPadding / pixelStride,
                    image.height,
                    Bitmap.Config.ARGB_8888
                )
                full.copyPixelsFromBuffer(plane.buffer)
                val bmp = if (rowPadding == 0) {
                    full
                } else {
                    Bitmap.createBitmap(full, 0, 0, image.width, image.height).also {
                        full.recycle()
                    }
                }
                CaptureState.setLatest(bmp)
            }
        } catch (_: Exception) {
            // إطار واحد معطوب لا يوقف الالتقاط.
        } finally {
            image.close()
        }
    }

    @Suppress("DEPRECATION")
    private fun readProjectionIntent(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_DATA, Intent::class.java)
        } else {
            intent.getParcelableExtra(EXTRA_DATA)
        }

    /** يصغّر الأبعاد بحيث لا يتجاوز الضلع الأطول 1280 ويجعلها زوجية. */
    private fun scaledSize(w: Int, h: Int): Pair<Int, Int> {
        val longSide = max(w, h)
        val s = if (longSide > MAX_SIDE) MAX_SIDE.toFloat() / longSide else 1f
        fun even(v: Float): Int = ((v.toInt()) / 2 * 2).coerceAtLeast(2)
        return even(w * s) to even(h * s)
    }

    private fun startInForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "التقاط الشاشة",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val n = buildNotification(open)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, n)
        }
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(open: PendingIntent): Notification {
        val b = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        return b.setContentTitle("الشريف كاست")
            .setContentText("يتم التقاط الشاشة")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    private fun release() {
        released = true
        CaptureState.active = false
        try {
            reader?.setOnImageAvailableListener(null, null)
        } catch (_: Exception) {
        }
        try {
            display?.release()
        } catch (_: Exception) {
        }
        display = null
        try {
            reader?.close()
        } catch (_: Exception) {
        }
        reader = null
        try {
            projection?.stop()
        } catch (_: Exception) {
        }
        projection = null
        thread?.quitSafely()
        thread = null
    }

    override fun onDestroy() {
        release()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_RESULT_CODE = "resultCode"
        const val EXTRA_DATA = "data"
        const val EXTRA_WIDTH = "width"
        const val EXTRA_HEIGHT = "height"
        const val EXTRA_DPI = "dpi"
        private const val CHANNEL_ID = "alshareef_capture"
        private const val NOTIF_ID = 4301
        private const val MAX_SIDE = 1280
        private const val SNAPSHOT_INTERVAL_MS = 200L
    }
}

package com.alshareef.alshareef_cast

import android.content.Context
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.Display
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream
import kotlin.math.max
import kotlin.math.min

/**
 * التقاط الشاشة (المرحلة 3): MediaProjection + VirtualDisplay + ImageReader،
 * وترميز كل إطار JPEG وإرساله إلى Dart عبر EventChannel.
 *
 * JPEG/MJPEG حل مؤقت لإثبات الالتقاط؛ المرحلة 4 تستبدله بـ WebRTC
 * (ترميز فيديو حقيقي) وتبقى هذه الطبقة مسؤولة عن الإذن والخدمة الأمامية.
 */
object ScreenCaptureManager {

    interface Listener {
        /** أوقف النظام الالتقاط من خارج التطبيق (لا يُستدعى عند إيقافنا نحن). */
        fun onCaptureStopped(reason: String?)
    }

    @Volatile
    var listener: Listener? = null

    /** مستقبِل الإطارات في Dart. يُضبط من MainActivity. */
    @Volatile
    var frameSink: EventChannel.EventSink? = null

    @Volatile
    var isCapturing: Boolean = false
        private set

    @Volatile
    private var fpsTarget: Int = 3

    private val mainHandler = Handler(Looper.getMainLooper())

    private var appContext: Context? = null
    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var handlerThread: HandlerThread? = null
    private var captureHandler: Handler? = null

    private var captureWidth = 0
    private var captureHeight = 0
    private var densityDpi = DisplayMetrics.DENSITY_DEFAULT
    private var maxShortSide = 720
    private var sequence = 0L
    private var lastEncodeMs = 0L
    private var stoppingIntentionally = false
    private var resizing = false

    private val projectionCallback = object : MediaProjection.Callback() {
        override fun onStop() {
            val intentional = stoppingIntentionally
            cleanup()
            if (!intentional) {
                mainHandler.post {
                    listener?.onCaptureStopped(
                        "أوقف النظام التقاط الشاشة. اضغط «إعادة طلب إذن الشاشة» للمتابعة."
                    )
                }
            }
        }
    }

    fun setFps(fps: Int) {
        fpsTarget = fps.coerceIn(1, 30)
    }

    /**
     * يبدأ الالتقاط بعد موافقة المستخدم. يجب أن تكون الخدمة الأمامية
     * قد بدأت قبل هذا الاستدعاء (شرط Android 14 لإنشاء VirtualDisplay).
     */
    fun start(
        context: Context,
        resultCode: Int,
        data: android.content.Intent,
        maxShortSide: Int,
        onResult: (Boolean, String?) -> Unit
    ) {
        if (isCapturing) {
            onResult(true, null)
            return
        }
        appContext = context.applicationContext
        this.maxShortSide = maxShortSide.coerceIn(240, 2160)
        stoppingIntentionally = false
        sequence = 0
        lastEncodeMs = 0

        val mpm = context.getSystemService(Context.MEDIA_PROJECTION_SERVICE)
            as MediaProjectionManager
        val proj = try {
            mpm.getMediaProjection(resultCode, data)
        } catch (e: Exception) {
            onResult(false, "رفض النظام بدء التقاط الشاشة: ${e.message}")
            return
        } ?: run {
            onResult(false, "رفض النظام بدء التقاط الشاشة.")
            return
        }
        projection = proj

        try {
            val thread = HandlerThread("alshareef-capture").apply { start() }
            handlerThread = thread
            val handler = Handler(thread.looper)
            captureHandler = handler

            // Android 14 يشترط تسجيل الـ Callback قبل createVirtualDisplay.
            proj.registerCallback(projectionCallback, handler)

            val (w, h) = targetSize()
            captureWidth = w
            captureHeight = h
            densityDpi = context.resources.displayMetrics.densityDpi

            val reader = newReader(w, h, handler)
            imageReader = reader
            virtualDisplay = proj.createVirtualDisplay(
                "alshareef-cast",
                w,
                h,
                densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                reader.surface,
                null,
                handler
            ) ?: throw IllegalStateException("لم يُنشئ النظام شاشة افتراضية")

            isCapturing = true
            onResult(true, null)
        } catch (e: Exception) {
            cleanup()
            try {
                proj.stop()
            } catch (_: Exception) {
            }
            onResult(false, "تعذر بدء التقاط الشاشة: ${e.message}")
        }
    }

    /** إيقاف من التطبيق نفسه. [notify] لإعلام Dart إن كان الإيقاف خارجيًا. */
    fun stop(notify: Boolean, reason: String? = null) {
        if (!isCapturing && projection == null) return
        stoppingIntentionally = true
        val proj = projection
        cleanup()
        try {
            proj?.stop()
        } catch (_: Exception) {
        }
        if (notify) {
            mainHandler.post { listener?.onCaptureStopped(reason) }
        }
    }

    private fun cleanup() {
        isCapturing = false
        try {
            virtualDisplay?.release()
        } catch (_: Exception) {
        }
        virtualDisplay = null
        try {
            imageReader?.close()
        } catch (_: Exception) {
        }
        imageReader = null
        try {
            projection?.unregisterCallback(projectionCallback)
        } catch (_: Exception) {
        }
        projection = null
        handlerThread?.quitSafely()
        handlerThread = null
        captureHandler = null
    }

    private fun newReader(w: Int, h: Int, handler: Handler): ImageReader {
        val reader = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 2)
        reader.setOnImageAvailableListener({ r -> onImage(r) }, handler)
        return reader
    }

    /** حجم الالتقاط: تصغير الشاشة حتى يصبح ضلعها الأقصر [maxShortSide] كحد أقصى. */
    private fun targetSize(): Pair<Int, Int> {
        val ctx = appContext
        var screenW = 1080
        var screenH = 1920
        if (ctx != null) {
            val dm = ctx.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
            val display = dm.getDisplay(Display.DEFAULT_DISPLAY)
            if (display != null) {
                @Suppress("DEPRECATION")
                val size = android.graphics.Point()
                @Suppress("DEPRECATION")
                display.getRealSize(size)
                if (size.x > 0 && size.y > 0) {
                    screenW = size.x
                    screenH = size.y
                }
            }
        }
        val shortSide = min(screenW, screenH)
        val scale = min(1.0, maxShortSide.toDouble() / shortSide)
        fun even(v: Double): Int {
            val n = (v * scale).toInt()
            return max(2, n - (n % 2))
        }
        return even(screenW.toDouble()) to even(screenH.toDouble())
    }

    private fun onImage(reader: ImageReader) {
        val image = try {
            reader.acquireLatestImage()
        } catch (_: Exception) {
            null
        } ?: return
        try {
            if (!isCapturing) return

            // تدوير الهاتف: أعد ضبط حجم الشاشة الافتراضية وتجاوز هذا الإطار.
            val (tw, th) = targetSize()
            if ((tw != captureWidth || th != captureHeight) && !resizing) {
                resizeCapture(tw, th)
                return
            }

            val now = SystemClock.elapsedRealtime()
            val intervalMs = 1000L / fpsTarget
            if (now - lastEncodeMs < intervalMs) return
            lastEncodeMs = now

            val plane = image.planes[0]
            val buffer = plane.buffer
            val pixelStride = plane.pixelStride
            val rowPadding = plane.rowStride - pixelStride * image.width
            val bitmapWidth = image.width + rowPadding / pixelStride

            var bitmap = Bitmap.createBitmap(
                bitmapWidth, image.height, Bitmap.Config.ARGB_8888
            )
            bitmap.copyPixelsFromBuffer(buffer)
            if (bitmapWidth != image.width) {
                val cropped = Bitmap.createBitmap(bitmap, 0, 0, image.width, image.height)
                bitmap.recycle()
                bitmap = cropped
            }

            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, 70, out)
            val jpeg = out.toByteArray()
            val w = bitmap.width
            val h = bitmap.height
            bitmap.recycle()

            sequence++
            val frame = mapOf<String, Any>(
                "jpeg" to jpeg,
                "width" to w,
                "height" to h,
                "sequence" to sequence,
                "capturedAtMs" to System.currentTimeMillis()
            )
            // EventSink يجب أن يُستدعى من الخيط الرئيسي.
            mainHandler.post {
                try {
                    frameSink?.success(frame)
                } catch (_: Exception) {
                }
            }
        } catch (_: Exception) {
            // إطار معطوب واحد لا يوقف الالتقاط؛ الإطار التالي يعوّضه.
        } finally {
            try {
                image.close()
            } catch (_: Exception) {
            }
        }
    }

    private fun resizeCapture(newW: Int, newH: Int) {
        val handler = captureHandler ?: return
        val vd = virtualDisplay ?: return
        resizing = true
        try {
            val oldReader = imageReader
            val reader = newReader(newW, newH, handler)
            vd.resize(newW, newH, densityDpi)
            vd.surface = reader.surface
            imageReader = reader
            captureWidth = newW
            captureHeight = newH
            try {
                oldReader?.close()
            } catch (_: Exception) {
            }
        } catch (_: Exception) {
            // إن رفض النظام تغيير الحجم نكمل بالحجم الحالي بدل إيقاف البث.
        } finally {
            resizing = false
        }
    }
}

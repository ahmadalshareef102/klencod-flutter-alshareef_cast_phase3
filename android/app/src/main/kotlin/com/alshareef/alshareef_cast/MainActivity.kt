package com.alshareef.alshareef_cast

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var hotspot: HotspotManager
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingCapture: MethodChannel.Result? = null
    private var pendingMaxShortSide: Int = 720
    private var methodChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        hotspot = HotspotManager(applicationContext)

        ScreenCaptureManager.listener = object : ScreenCaptureManager.Listener {
            override fun onCaptureStopped(reason: String?) {
                stopService(Intent(this@MainActivity, ScreenCaptureService::class.java))
                runOnUiThread {
                    methodChannel?.invokeMethod("captureStopped", reason)
                }
            }
        }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, FRAMES_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    ScreenCaptureManager.frameSink = events
                }

                override fun onCancel(arguments: Any?) {
                    ScreenCaptureManager.frameSink = null
                }
            })

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureNetworkPermissions" -> ensurePermission(result)
                "startHotspot" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU && !locationEnabled()) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "code" to "location_off",
                                "message" to "فعّل خدمة الموقع (GPS) في الهاتف؛ يشترطها Android لنقطة الاتصال المحلية."
                            )
                        )
                    } else {
                        hotspot.start { result.success(it) }
                    }
                }
                "stopHotspot" -> {
                    hotspot.stop()
                    result.success(null)
                }
                "shareText" -> {
                    val text = call.argument<String>("text")
                    if (text.isNullOrEmpty()) {
                        result.error("bad_args", "لا يوجد نص للمشاركة", null)
                    } else {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        startActivity(Intent.createChooser(send, "مشاركة بيانات الاتصال"))
                        result.success(null)
                    }
                }
                "startCapture" -> {
                    pendingMaxShortSide =
                        call.argument<Int>("maxShortSide") ?: 720
                    startCapture(result)
                }
                "stopCapture" -> {
                    ScreenCaptureManager.stop(notify = false)
                    stopService(
                        Intent(this, ScreenCaptureService::class.java)
                    )
                    result.success(null)
                }
                "setCaptureFps" -> {
                    ScreenCaptureManager.setFps(
                        call.argument<Int>("fps") ?: 3
                    )
                    result.success(null)
                }
                "localAddresses" -> result.success(NetworkUtils.localAddresses())
                else -> result.notImplemented()
            }
        }
    }

    /** يعرض حوار إذن التقاط الشاشة؛ النتيجة تصل في onActivityResult. */
    private fun startCapture(result: MethodChannel.Result) {
        if (ScreenCaptureManager.isCapturing) {
            result.success(mapOf("ok" to true))
            return
        }
        if (pendingCapture != null) {
            result.error("busy", "طلب إذن شاشة آخر قيد التنفيذ", null)
            return
        }
        pendingCapture = result
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE)
            as MediaProjectionManager
        @Suppress("DEPRECATION")
        startActivityForResult(mpm.createScreenCaptureIntent(), REQ_CAPTURE)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_CAPTURE) return
        val pending = pendingCapture ?: return
        pendingCapture = null
        if (resultCode != RESULT_OK || data == null) {
            pending.success(
                mapOf(
                    "ok" to false,
                    "code" to "denied",
                    "message" to "رفض المستخدم إذن التقاط الشاشة."
                )
            )
            return
        }
        ScreenCaptureService.startCallback = { ok, message ->
            runOnUiThread {
                pending.success(
                    mapOf(
                        "ok" to ok,
                        "code" to if (ok) null else "failed",
                        "message" to message
                    )
                )
            }
        }
        val service = Intent(this, ScreenCaptureService::class.java).apply {
            action = ScreenCaptureService.ACTION_START
            putExtra(ScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
            putExtra(ScreenCaptureService.EXTRA_RESULT_DATA, data)
            putExtra(ScreenCaptureService.EXTRA_MAX_SHORT_SIDE, pendingMaxShortSide)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(service)
            } else {
                startService(service)
            }
        } catch (e: Exception) {
            ScreenCaptureService.startCallback = null
            pending.success(
                mapOf(
                    "ok" to false,
                    "code" to "failed",
                    "message" to "تعذر بدء خدمة التقاط الشاشة: ${e.message}"
                )
            )
        }
    }

    private fun requiredPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
            Manifest.permission.NEARBY_WIFI_DEVICES
        else Manifest.permission.ACCESS_FINE_LOCATION

    private fun ensurePermission(result: MethodChannel.Result) {
        val p = requiredPermission()
        if (checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        if (pendingPermission != null) {
            result.error("busy", "طلب صلاحية آخر قيد التنفيذ", null)
            return
        }
        pendingPermission = result
        requestPermissions(arrayOf(p), REQ_PERMISSION)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMISSION) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermission?.success(granted)
            pendingPermission = null
        }
    }

    private fun locationEnabled(): Boolean {
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lm.isLocationEnabled
        } else {
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }
    }

    override fun onDestroy() {
        ScreenCaptureManager.stop(notify = false)
        stopService(Intent(this, ScreenCaptureService::class.java))
        if (::hotspot.isInitialized) hotspot.stop()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "alshareef/cast"
        const val FRAMES_CHANNEL = "alshareef/cast_frames"
        const val REQ_PERMISSION = 4201
        const val REQ_CAPTURE = 4203
    }
}

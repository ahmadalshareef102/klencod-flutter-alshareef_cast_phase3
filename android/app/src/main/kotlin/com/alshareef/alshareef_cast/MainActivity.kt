package com.alshareef.alshareef_cast

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.util.DisplayMetrics
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private lateinit var hotspot: HotspotManager
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingCapture: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        hotspot = HotspotManager(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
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
                    "localAddresses" -> result.success(NetworkUtils.localAddresses())
                    "requestCapture" -> requestCapture(result)
                    "stopCapture" -> {
                        stopService(Intent(this, CaptureService::class.java))
                        result.success(null)
                    }
                    "captureStats" -> result.success(
                        mapOf(
                            "active" to CaptureState.active,
                            "frames" to CaptureState.frames,
                            "width" to CaptureState.width,
                            "height" to CaptureState.height,
                            "error" to CaptureState.error,
                            "stoppedBySystem" to CaptureState.stoppedBySystem
                        )
                    )
                    "captureSnapshot" -> io.execute {
                        val bytes = try {
                            CaptureState.jpeg(60)
                        } catch (e: Exception) {
                            null
                        }
                        runOnUiThread { result.success(bytes) }
                    }
                    else -> result.notImplemented()
                }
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

    @Suppress("DEPRECATION")
    private fun requestCapture(result: MethodChannel.Result) {
        if (pendingCapture != null) {
            result.error("busy", "طلب التقاط آخر قيد التنفيذ", null)
            return
        }
        pendingCapture = result
        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        startActivityForResult(mgr.createScreenCaptureIntent(), REQ_CAPTURE)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_CAPTURE) return
        val r = pendingCapture
        pendingCapture = null
        if (resultCode == RESULT_OK && data != null) {
            CaptureState.reset()
            val dm = DisplayMetrics()
            windowManager.defaultDisplay.getRealMetrics(dm)
            val svc = Intent(this, CaptureService::class.java)
                .putExtra(CaptureService.EXTRA_RESULT_CODE, resultCode)
                .putExtra(CaptureService.EXTRA_DATA, data)
                .putExtra(CaptureService.EXTRA_WIDTH, dm.widthPixels)
                .putExtra(CaptureService.EXTRA_HEIGHT, dm.heightPixels)
                .putExtra(CaptureService.EXTRA_DPI, dm.densityDpi)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(svc)
            } else {
                startService(svc)
            }
            r?.success(true)
        } else {
            r?.success(false)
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
        if (::hotspot.isInitialized) hotspot.stop()
        stopService(Intent(this, CaptureService::class.java))
        io.shutdown()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL = "alshareef/cast"
        const val REQ_PERMISSION = 4201
        const val REQ_CAPTURE = 4202
    }
}

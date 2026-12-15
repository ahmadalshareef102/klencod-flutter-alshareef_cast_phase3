package com.alshareef.alshareef_cast

import android.annotation.SuppressLint
import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper

/** يدير LocalOnlyHotspot. لا يخترع نتائج: يعيد ما يرجعه النظام فقط. */
@SuppressLint("NewApi")
class HotspotManager(context: Context) {
    private val wifi =
        context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var starting = false

    @SuppressLint("MissingPermission")
    fun start(onDone: (Map<String, Any?>) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            onDone(failure("unsupported", "نقطة الاتصال المحلية تتطلب Android 8 أو أحدث."))
            return
        }
        reservation?.let { onDone(success(it)); return }
        if (starting) {
            onDone(failure("busy", "جارٍ تشغيل نقطة الاتصال بالفعل."))
            return
        }
        starting = true
        try {
            wifi.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(r: WifiManager.LocalOnlyHotspotReservation) {
                    starting = false
                    reservation = r
                    onDone(success(r))
                }

                override fun onStopped() {
                    reservation = null
                }

                override fun onFailed(reason: Int) {
                    starting = false
                    onDone(failure(codeFor(reason), messageFor(reason)))
                }
            }, Handler(Looper.getMainLooper()))
        } catch (e: SecurityException) {
            starting = false
            onDone(failure("permission", "رفض النظام الصلاحية اللازمة لنقطة الاتصال."))
        } catch (e: IllegalStateException) {
            starting = false
            onDone(failure("generic", "تعذر تشغيل نقطة الاتصال: ${e.message}"))
        }
    }

    fun stop() {
        try {
            reservation?.close()
        } catch (e: Exception) {
        }
        reservation = null
        starting = false
    }

    private fun success(r: WifiManager.LocalOnlyHotspotReservation): Map<String, Any?> {
        var ssid: String? = null
        var pass: String? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val c = r.softApConfiguration
            ssid = c.ssid
            pass = c.passphrase
        } else {
            @Suppress("DEPRECATION")
            val c = r.wifiConfiguration
            ssid = c?.SSID?.trim('"')
            pass = c?.preSharedKey?.trim('"')
        }
        return mapOf("ok" to true, "ssid" to ssid, "password" to pass)
    }

    private fun failure(code: String, message: String): Map<String, Any?> =
        mapOf("ok" to false, "code" to code, "message" to message)

    private fun codeFor(reason: Int) = when (reason) {
        WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL -> "no_channel"
        WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE -> "incompatible_mode"
        WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED -> "tethering_disallowed"
        else -> "generic"
    }

    private fun messageFor(reason: Int) = when (reason) {
        WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL ->
            "لا توجد قناة Wi-Fi متاحة لنقطة الاتصال."
        WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE ->
            "وضع Wi-Fi الحالي لا يسمح بنقطة اتصال محلية (جرّب إيقاف نقطة الاتصال العادية)."
        WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED ->
            "النظام أو سياسة الجهاز يمنع إنشاء نقطة اتصال."
        else -> "رفض النظام إنشاء نقطة الاتصال المحلية (خطأ عام)."
    }
}

package com.alshareef.alshareef_cast

import java.net.Inet4Address
import java.net.NetworkInterface

object NetworkUtils {
    /** عناوين IPv4 الخاصة الفعلية على واجهات الشبكة المفعّلة. الاختيار يتم في Dart. */
    fun localAddresses(): List<Map<String, String>> {
        val out = mutableListOf<Map<String, String>>()
        val interfaces = try {
            NetworkInterface.getNetworkInterfaces()
        } catch (e: Exception) {
            null
        } ?: return out
        for (nif in interfaces) {
            try {
                if (!nif.isUp || nif.isLoopback) continue
                for (addr in nif.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                        val host = addr.hostAddress ?: continue
                        out.add(mapOf("interface" to nif.name, "address" to host))
                    }
                }
            } catch (e: Exception) {
            }
        }
        return out
    }
}

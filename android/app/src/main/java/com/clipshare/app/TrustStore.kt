package com.clipshare.app

import android.content.Context
import android.content.SharedPreferences

/**
 * Persistent trust store for screenshot auto-accept.
 * Once a user taps "Always accept from [device]", future screenshots
 * from that device are auto-saved without prompting.
 */
class TrustStore(context: Context) {
    private val prefs: SharedPreferences =
        context.getSharedPreferences("clipshare_trust", Context.MODE_PRIVATE)

    fun isTrusted(deviceName: String): Boolean =
        prefs.getBoolean("trust_${deviceName.trim()}", false)

    fun setTrusted(deviceName: String, trusted: Boolean) {
        prefs.edit().putBoolean("trust_${deviceName.trim()}", trusted).apply()
    }
}

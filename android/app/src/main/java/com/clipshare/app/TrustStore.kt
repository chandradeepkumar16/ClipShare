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

    // Display names can change or collide. Consent belongs to the authenticated
    // paired identity; legacy name-only entries require confirmation once.
    fun isTrusted(peerId: String): Boolean =
        peerId.isNotBlank() && PairingManager.isTrusted(peerId) &&
            prefs.getBoolean("screenshot_peer_$peerId", false)

    /** Call on a worker dispatcher: acknowledgement requires a durable write. */
    fun setTrusted(peerId: String, trusted: Boolean) {
        require(peerId.isNotBlank() && PairingManager.isTrusted(peerId)) { "Screenshot sender is no longer paired" }
        check(prefs.edit().putBoolean("screenshot_peer_$peerId", trusted).commit()) { "Could not save screenshot consent" }
    }

    fun isDynamicNotchEnabled(): Boolean =
        prefs.getBoolean("dynamic_notch_enabled", true)

    fun setDynamicNotchEnabled(enabled: Boolean) {
        prefs.edit().putBoolean("dynamic_notch_enabled", enabled).apply()
    }
}

package com.clipshare.app

import android.content.Context

object MediaAutoShare {
    private fun prefs(context: Context) = context.getSharedPreferences("media_auto_share", Context.MODE_PRIVATE)
    fun enabled(context: Context) = prefs(context).getBoolean("enabled", false)
    fun setEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean("enabled", enabled).apply()
    }
}

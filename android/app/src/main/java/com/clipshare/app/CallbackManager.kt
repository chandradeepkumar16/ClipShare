package com.clipshare.app

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.telecom.TelecomManager
import android.telephony.PhoneNumberUtils
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.util.UUID

/** Callbacks are opt-in and originate only from the authenticated peer route. */
internal object CallbackManager {
    data class Result(val http: Int, val json: JSONObject)
    private fun prefs(c: Context) = c.getSharedPreferences("nearbind_callbacks", Context.MODE_PRIVATE)
    fun enabled(c: Context) = prefs(c).getBoolean("enabled", false)
    fun setEnabled(c: Context, value: Boolean) { prefs(c).edit().putBoolean("enabled", value).apply() }
    fun allowed(c: Context, permission: String) = c.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun candidates(c: Context, name: String): List<String> {
        if (name.isBlank() || name.length > 80 || !allowed(c, Manifest.permission.READ_CONTACTS)) return emptyList()
        return runCatching {
            val rows = mutableListOf<Pair<String, String>>()
            val uri = Uri.withAppendedPath(Phone.CONTENT_FILTER_URI, Uri.encode(name))
            c.contentResolver.query(uri, arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER), null, null, null)?.use { cursor ->
                while (cursor.moveToNext() && rows.size < 80) rows.add(cursor.getString(0).orEmpty() to cursor.getString(1).orEmpty())
            }
            CallbackNumbers.exactMatches(name, rows)
        }.getOrDefault(emptyList())
    }

    fun result(http: Int, status: String, message: String, phoneAction: Boolean = false) = Result(http,
        JSONObject().put("status", status).put("message", message).put("requiresPhoneAction", phoneAction))

    @Suppress("DEPRECATION")
    fun placePhoneCall(c: Context, raw: String): Result {
        val number = CallbackNumbers.normalize(raw)
        if (number.isEmpty()) return result(400, "invalid_number", "No valid callable number was selected.")
        if (!c.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY))
            return result(503, "unavailable", "This device does not support SIM phone calls.")
        if (!enabled(c) || !allowed(c, Manifest.permission.CALL_PHONE))
            return result(409, "needs_setup", "Enable phone callbacks and Phone permission in NearBind on your phone.", true)
        val telecom = c.getSystemService(TelecomManager::class.java)
            ?: return result(503, "unavailable", "This device has no phone-call service.")
        return try {
            if (PhoneNumberUtils.isEmergencyNumber(number))
                return result(400, "emergency_not_supported", "Emergency numbers must be dialled directly on the phone.")
            if (allowed(c, Manifest.permission.READ_PHONE_STATE) && telecom.isInCall)
                return result(409, "already_in_call", "The phone already has an active call.")
            // Unlike ACTION_DIAL, this actually asks Android Telecom to place the call.
            telecom.placeCall(Uri.fromParts("tel", number, null), Bundle())
            result(202, "call_requested", "Call requested on your phone. Check the phone if Android asks you to select a SIM.")
        } catch (_: SecurityException) {
            result(409, "phone_permission_required", "Android blocked calling. Review Phone permission in NearBind on your phone.", true)
        } catch (_: Exception) {
            result(503, "call_failed", "Android could not place the call. Check the SIM and phone service.", true)
        }
    }

    fun request(c: Context, request: JSONObject): Result {
        val raw = request.optString("phoneNumber").trim()
        val name = request.optString("displayName").trim().take(80)
        val kind = request.optString("callKind", "phone")
        if (kind !in setOf("phone", "whatsapp")) return result(400, "invalid_kind", "Unsupported callback type.")
        val explicit = CallbackNumbers.normalize(raw)
        if (raw.isNotEmpty() && explicit.isEmpty()) return result(400, "invalid_number", "The callback number is invalid.")
        val choices = if (explicit.isNotEmpty()) listOf(explicit) else candidates(c, name)
        val number = choices.singleOrNull().orEmpty()
        val preview = request.optBoolean("preview", false)
        if (!preview && kind == "phone" && number.isNotEmpty() && enabled(c) && allowed(c, Manifest.permission.CALL_PHONE))
            return placePhoneCall(c, number)

        val intent = Intent(c, CallbackActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra("display_name", name); putExtra("phone_number", number)
            putExtra("call_kind", kind); putExtra("preview", preview)
        }
        val pending = PendingIntent.getActivity(c, UUID.randomUUID().hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val manager = c.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(
            "clipshare_callbacks", "Callback requests", NotificationManager.IMPORTANCE_HIGH))
        val message = when {
            preview -> "Review the callback on your phone. No call has been placed."
            !enabled(c) || !allowed(c, Manifest.permission.CALL_PHONE) -> "Tap the phone notification to set up callbacks and permissions."
            choices.size > 1 -> "Tap the phone notification to choose which contact number to call."
            number.isEmpty() -> "Tap the phone notification to choose the caller from Contacts."
            else -> "Tap the phone notification to open this contact in WhatsApp, then tap Call there."
        }
        val process = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(process)
        val foreground = process.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        if (foreground) c.startActivity(intent)
        if (Build.VERSION.SDK_INT < 33 || allowed(c, Manifest.permission.POST_NOTIFICATIONS)) {
            manager.notify(4200, NotificationCompat.Builder(c, "clipshare_callbacks")
                .setSmallIcon(R.drawable.ic_nearbind_status).setContentTitle("NearBind callback · ${name.ifBlank { "Choose caller" }}")
                .setContentText(message).setStyle(NotificationCompat.BigTextStyle().bigText(message))
                .setContentIntent(pending).setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_HIGH).build())
        } else if (!foreground) {
            return result(409, "notification_permission_required", "Open NearBind on your phone to set up callbacks or allow its notifications.", true)
        }
        return result(202, if (preview) "review_on_phone" else if (!enabled(c)) "needs_setup" else "needs_phone_action", message, true)
    }
}

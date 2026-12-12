package com.clipshare.app

import android.app.Notification
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap

/** User-owned privacy and delivery preferences for notification mirroring. */
object NotificationSyncPreferences {
    private const val FILE = "notification_sync"
    private fun prefs(context: Context) = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
    fun enabled(context: Context) = prefs(context).getBoolean("enabled", false)
    fun setEnabled(context: Context, value: Boolean) {
        prefs(context).edit().putBoolean("enabled", value).apply()
        if (!value) NotificationSyncOutbox.clear(context)
    }
    fun hideContent(context: Context) = prefs(context).getBoolean("hide_content", true)
    fun setHideContent(context: Context, value: Boolean) { prefs(context).edit().putBoolean("hide_content", value).apply() }
    fun excluded(context: Context) = prefs(context).getStringSet("excluded", emptySet()).orEmpty()
    fun setExcluded(context: Context, value: Set<String>) { prefs(context).edit().putStringSet("excluded", value.toSet()).apply() }
    /** Empty means all trusted peers except this device; otherwise only these device IDs. */
    fun targets(context: Context) = prefs(context).getStringSet("targets", emptySet()).orEmpty()
    fun setTargets(context: Context, value: Set<String>) { prefs(context).edit().putStringSet("targets", value.toSet()).apply() }
    fun listenerAllowed(context: Context): Boolean {
        val component = ComponentName(context, ClipShareNotificationListener::class.java)
        val enabled = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners").orEmpty()
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == component }
    }
}

/** NotificationListenerService supplies event-driven post/update/removal callbacks. */
class ClipShareNotificationListener : NotificationListenerService() {
    companion object {
        @Volatile var instance: ClipShareNotificationListener? = null
        private const val TAG = "ClipShare_Notification"
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val sourceKeys = ConcurrentHashMap<String, String>()
    private val postedNotifications = ConcurrentHashMap<String, StatusBarNotification>()
    private val callStartedAt = ConcurrentHashMap<String, Long>()
    private val callPhases = ConcurrentHashMap<String, String>()
    private val answerRequests = ConcurrentHashMap<String, CompletableDeferred<Boolean>>()
    private val callSessions = ConcurrentHashMap<String, String>()
    @Volatile private var mutedRingerNotificationId: String? = null
    @Volatile private var previousRingerVolume: Int? = null
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    @Volatile private var restoreRingerTask: Runnable? = null
    private var deliveryJob: kotlinx.coroutines.Job? = null

    override fun onCreate() {
        super.onCreate(); instance = this
        recoverInterruptedRingerMute()
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        val active = activeNotifications.orEmpty()
        Log.i(TAG, "Listener connected; active=${active.size}, sync=${NotificationSyncPreferences.enabled(this)}, excluded=${NotificationSyncPreferences.excluded(this).size}")
        Log.i(TAG, "Active packages: ${active.joinToString { it.packageName + "@" + it.user }}")
        active.forEach { sbn ->
            sourceKeys[eventKey(sbn)] = sbn.key
            // Android may bind/rebind the listener while notifications are already present.
            // Re-enqueue only active notifications; stable IDs coalesce duplicates in the outbox.
            capturePostedNotification(sbn, "listener-connected")
        }
        deliveryJob?.cancel()
        deliveryJob = scope.launch {
            while (isActive) {
                NotificationSyncOutbox.flush(this@ClipShareNotificationListener)
                delay(25_000L)
            }
        }
        scope.launch { NotificationSyncOutbox.flush(this@ClipShareNotificationListener) }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        capturePostedNotification(sbn, "posted")
    }

    private fun capturePostedNotification(sbn: StatusBarNotification, source: String) {
        val notification = sbn.notification
        val isTelephonyCall = isTelephonyCall(sbn)
        val whatsappCallHint = sbn.packageName == "com.whatsapp" && (
            notification.category == Notification.CATEGORY_CALL ||
                notification.extras.getInt("android.callType", 0) != 0 ||
                notification.fullScreenIntent != null)
        val excluded = sbn.packageName in NotificationSyncPreferences.excluded(this)
        val groupSummary = notification.flags and Notification.FLAG_GROUP_SUMMARY != 0
        // Group summaries aggregate child notifications. Forwarding both produces duplicate desktop entries.
        if (groupSummary && !isTelephonyCall && !whatsappCallHint) {
            if (sbn.packageName == "com.whatsapp") Log.i(TAG, "Skip WhatsApp group summary ($source); individual notification is forwarded")
            return
        }
        if (!NotificationSyncPreferences.enabled(this) || sbn.packageName == packageName ||
            sbn.isOngoing && notification.flags and Notification.FLAG_FOREGROUND_SERVICE != 0 && !isTelephonyCall && !whatsappCallHint || excluded) {
            if (sbn.packageName == "com.whatsapp") Log.i(TAG, "Skip WhatsApp ($source): sync=${NotificationSyncPreferences.enabled(this)}, excluded=$excluded, ongoing=${sbn.isOngoing}, flags=${sbn.notification.flags}, user=${sbn.user}")
            return
        }
        if (sbn.packageName == "com.whatsapp") Log.i(TAG, "Capture WhatsApp ($source): id=${sbn.id}, tag=${sbn.tag != null}, groupSummary=${sbn.notification.flags and Notification.FLAG_GROUP_SUMMARY != 0}, user=${sbn.user}, visibility=${sbn.notification.visibility}")
        val eventId = eventKey(sbn)
        sourceKeys[eventId] = sbn.key
        val extras = notification.extras
        val privateContent = NotificationSyncPreferences.hideContent(this) || notification.visibility == Notification.VISIBILITY_SECRET
        val title = if (privateContent) "New notification" else extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty().take(180)
        val message = if (privateContent) "Content hidden by your ClipShare privacy setting" else listOf(
            extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString(),
            extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
        ).firstOrNull { !it.isNullOrBlank() }.orEmpty().take(1200)
        val appName = try { packageManager.getApplicationLabel(packageManager.getApplicationInfo(sbn.packageName, 0)).toString() }
            catch (_: Exception) { sbn.packageName.substringAfterLast('.') }
        val rawTitle = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val rawText = listOf(Notification.EXTRA_BIG_TEXT, Notification.EXTRA_TEXT, Notification.EXTRA_SUB_TEXT)
            .mapNotNull { extras.getCharSequence(it)?.toString() }
            .plus(extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES).orEmpty().map { it.toString() })
            .joinToString(" ")
        val availableCallActions = callActions(notification)
        val callType = extras.getInt("android.callType", 0)
        val text = "$rawTitle $rawText"
        val terminal = Regex("(?i)\\b(missed|ended|declined|rejected|disconnected)\\b").containsMatchIn(text)
        val incomingActions = availableCallActions.any { it.first in setOf("answer", "decline") }
        val endAction = availableCallActions.any { it.first == "end" }
        val callLike = isTelephonyCall || whatsappCallHint || (sbn.packageName == "com.whatsapp" &&
            (
                ((incomingActions || endAction) && Regex("(?i)\\b(call|ringing)\\b").containsMatchIn(text))))
        val previousPhase = callPhases[eventId]
        // CallStyle ONGOING includes dialing; it is not a connected signal.
        val explicitActive = Regex("(?i)\\b(connected|talking)\\b|(?<!\\d)\\d{1,2}:\\d{2}(?::\\d{2})?(?!\\d)").containsMatchIn(rawText)
        val explicitIncoming = Regex("(?i)\\b(incoming|ringing|call from|is calling)\\b").containsMatchIn(text)
        val explicitOutgoing = !explicitIncoming && (Regex("(?i)\\b(outgoing|dialing|placing call)\\b").containsMatchIn(text) ||
            Regex("(?i)^\\s*calling\\b").containsMatchIn(rawTitle) || Regex("(?i)^\\s*calling\\b").containsMatchIn(rawText))
        val callPhase = when {
            !callLike && previousPhase != null -> "ended"
            !callLike -> ""
            terminal -> "ended"
            explicitOutgoing -> "outgoing"
            callType == 1 || availableCallActions.any { it.first == "answer" } -> "incoming"
            callType == 2 && extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER, false) -> "active"
            explicitActive -> "active"
            previousPhase == "active" -> "active"
            previousPhase == "outgoing" -> "outgoing"
            explicitIncoming && callType != 2 -> "incoming"
            callType == 2 || endAction -> if (previousPhase == "incoming") "connecting" else "outgoing"
            else -> "connecting"
        }
        if (callPhase == "active") {
            callStartedAt.putIfAbsent(eventId, System.currentTimeMillis())
        } else callStartedAt.remove(eventId)
        if (callPhase.isNotEmpty() && callPhase != "ended") callPhases[eventId] = callPhase else callPhases.remove(eventId)
        if (callPhase.isNotEmpty() && callPhase != "ended") callSessions.putIfAbsent(eventId, java.util.UUID.randomUUID().toString())
        if (callPhase != "incoming") answerRequests[eventId]?.complete(callPhase in setOf("connecting", "active"))
        if (callPhase.isEmpty() || callPhase == "ended") callSessions.remove(eventId)
        if (callLike || previousPhase != null) Log.i(TAG, "Call event id=$eventId phase=$callPhase type=$callType actions=${availableCallActions.map { it.first }} chronometer=${extras.getBoolean(Notification.EXTRA_SHOW_CHRONOMETER, false)} profile=${sbn.user}")
        postedNotifications[eventId] = sbn
        val callActions = if (callLike && callPhase != "ended") availableCallActions.filter {
            when (callPhase) {
                "incoming" -> it.first in setOf("answer", "decline", "end")
                "outgoing", "connecting", "active" -> it.first == "end"
                else -> false
            }
        } else emptyList()
        val actionMetadata = callActions.map { JSONObject().put("id", it.first).put("label", it.second) }.toMutableList()
        if (callLike && callPhase in setOf("outgoing", "connecting", "active") && actionMetadata.none { it.optString("id") == "end" } &&
            availableCallActions.any { it.first == "decline" }) {
            actionMetadata.add(JSONObject().put("id", "end").put("label", "End call"))
        }
        if (callLike && callPhase == "incoming") {
            actionMetadata.add(JSONObject().put("id", "mute").put("label", "Mute ringer"))
        }
        if (callLike && callPhase != "ended" && isCarrierCall(sbn) && actionMetadata.none { it.optString("id") in setOf("end", "decline") }) {
            actionMetadata.add(JSONObject().put("id", "end").put("label", if (callPhase == "incoming") "Decline" else "End call"))
        }
        val personName = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            @Suppress("DEPRECATION")
            (extras.getParcelable<android.app.Person>("android.callPerson")?.name?.toString().orEmpty())
        } else ""
        val callDisplayName = if (privateContent) "" else callDisplayName(personName, rawTitle, rawText, appName)
        val event = JSONObject()
            .put("action", "upsert").put("notificationId", eventId)
            .put("packageName", sbn.packageName).put("appName", appName.take(100))
            .put("title", title).put("message", message)
            .put("timestamp", System.currentTimeMillis()).put("revision", System.currentTimeMillis())
            .put("groupKey", sbn.groupKey ?: "").put("groupSummary", notification.flags and Notification.FLAG_GROUP_SUMMARY != 0)
            .put("ongoing", sbn.isOngoing).put("clearable", sbn.isClearable)
            .put("callNotification", callLike || callPhase == "ended")
            .put("callPhase", callPhase)
            .put("callStartedAt", callStartedAt[eventId] ?: 0L)
            .put("callDisplayName", callDisplayName)
            .put("callActions", JSONArray(actionMetadata))
            .put("appIcon", appIcon(sbn.packageName))
            .put("targetIds", JSONArray(NotificationSyncPreferences.targets(this)))
        NotificationSyncOutbox.enqueue(this, event)
        scope.launch { NotificationSyncOutbox.flush(this@ClipShareNotificationListener) }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification, rankingMap: RankingMap, reason: Int) {
        val id = eventKey(sbn)
        answerRequests[id]?.complete(false)
        callSessions.remove(id)
        val wasCall = callPhases.containsKey(id)
        if (callPhases.containsKey(id)) Log.i(TAG, "Call notification removed id=$id reason=$reason")
        restoreMutedRinger(id)
        if (!NotificationSyncPreferences.enabled(this) || sbn.packageName == packageName || sbn.packageName in NotificationSyncPreferences.excluded(this)) return
        sourceKeys.remove(id)
        postedNotifications.remove(id)
        callStartedAt.remove(id); callPhases.remove(id)
        NotificationSyncOutbox.enqueue(this, JSONObject().put("action", "remove").put("notificationId", id)
            .put("packageName", sbn.packageName).put("timestamp", System.currentTimeMillis())
            .put("callNotification", wasCall)
            .put("callRemovalReason", reason)
            .put("targetIds", JSONArray(NotificationSyncPreferences.targets(this))))
        scope.launch { NotificationSyncOutbox.flush(this@ClipShareNotificationListener) }
    }

    override fun onDestroy() {
        answerRequests.values.forEach { it.complete(false) }; callSessions.clear()
        mutedRingerNotificationId?.let(::restoreMutedRinger)
        deliveryJob?.cancel(); scope.cancel(); if (instance === this) instance = null; super.onDestroy()
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) requestRebind(ComponentName(this, ClipShareNotificationListener::class.java))
    }

    internal fun dismissOriginal(notificationId: String) {
        val key = sourceKeys[notificationId] ?: activeNotifications.orEmpty().firstOrNull { eventKey(it) == notificationId }?.key ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) cancelNotification(key)
    }

    /** Invokes only call actions exposed by the current trusted call notification. */
    internal suspend fun performCallAction(notificationId: String, requestedAction: String): Boolean {
        if (requestedAction !in setOf("answer", "decline", "mute", "unmute", "end")) return false
        val sbn = activeNotifications.orEmpty().firstOrNull { eventKey(it) == notificationId } ?: return false
        val notification = sbn.notification
        val availableCallActions = callActions(notification)
        val callLike = isTelephonyCall(sbn) ||
            (sbn.packageName == "com.whatsapp" && (notification.category == Notification.CATEGORY_CALL ||
                availableCallActions.any { it.first in setOf("answer", "decline", "end") } && listOf(
                notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty(),
                notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty(),
                notification.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
            ).any { Regex("(?i)\\b(call|calling|ringing)\\b").containsMatchIn(it) }))
        if (!callLike) return false
        val action = availableCallActions.firstOrNull { it.first == requestedAction }
            ?: if (requestedAction == "end" && callPhases[notificationId] in setOf("outgoing", "connecting", "active"))
                availableCallActions.firstOrNull { it.first == "decline" } else null
        if (requestedAction in setOf("mute", "unmute") && action == null) {
            if (callPhases[notificationId] == "incoming") return requestedAction == "mute" && muteRinger(notificationId)
            return try {
                (getSystemService(Context.AUDIO_SERVICE) as AudioManager).isMicrophoneMute = requestedAction == "mute"
                true
            } catch (error: Exception) { Log.w(TAG, "Microphone control failed", error); false }
        }
        if (requestedAction == "end" && action == null) {
            if (!isCarrierCall(sbn)) return false
            if (checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
                Log.w(TAG, "End call requires ANSWER_PHONE_CALLS permission")
                return false
            }
            return try {
                val telecom = getSystemService(Context.TELECOM_SERVICE) as android.telecom.TelecomManager
                telecom.endCall()
            } catch (error: Exception) {
                Log.w(TAG, "Android did not allow ending this call", error)
                false
            }
        }
        action ?: return false
        if (requestedAction == "answer") return answerIncomingCall(notificationId)
        return try {
            action.third.send()
            true
        } catch (error: PendingIntent.CanceledException) {
            Log.w(TAG, "Call action expired for $notificationId", error); false
        } catch (error: Exception) {
            Log.w(TAG, "Call action failed for $notificationId", error); false
        }
    }

    private suspend fun answerIncomingCall(notificationId: String): Boolean {
        val session = callSessions[notificationId] ?: return false
        if (callPhases[notificationId] != "incoming") return false
        val result = CompletableDeferred<Boolean>()
        val existing = answerRequests.putIfAbsent(notificationId, result)
        if (existing != null) return withTimeoutOrNull(3500L) { existing.await() } ?: false
        val started = android.os.SystemClock.elapsedRealtime()
        return try {
            withContext(Dispatchers.Main.immediate) {
                val manager = getSystemService(Context.WINDOW_SERVICE) as android.view.WindowManager
                var status: android.widget.TextView? = null
                try {
                    val process = android.app.ActivityManager.RunningAppProcessInfo()
                    android.app.ActivityManager.getMyMemoryState(process)
                    if (Build.VERSION.SDK_INT >= 34 && process.importance != android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND) {
                        if (!Settings.canDrawOverlays(this@ClipShareNotificationListener)) return@withContext false
                        val view = android.widget.TextView(this@ClipShareNotificationListener).apply {
                            text = "ClipShare · Answering call…"
                            textSize = 16f
                            setTextColor(android.graphics.Color.WHITE)
                            setBackgroundColor(android.graphics.Color.rgb(24, 26, 32))
                            setPadding(32, 24, 32, 24)
                        }
                        status = view
                        val params = android.view.WindowManager.LayoutParams(
                            android.view.WindowManager.LayoutParams.WRAP_CONTENT,
                            android.view.WindowManager.LayoutParams.WRAP_CONTENT,
                            android.view.WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                            android.view.WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                                android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                                android.view.WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                            android.graphics.PixelFormat.TRANSLUCENT
                        ).apply { gravity = android.view.Gravity.TOP or android.view.Gravity.CENTER_HORIZONTAL; y = 100 }
                        manager.addView(view, params)
                        // Register on the attached observer; pre-attachment callbacks can be lost.
                        val rendered = CompletableDeferred<Unit>()
                        view.viewTreeObserver.registerFrameCommitCallback { rendered.complete(Unit) }
                        view.invalidate()
                        if (withTimeoutOrNull(600L) { rendered.await(); true } != true) {
                            Log.w(TAG, "Answer window did not render id=$notificationId")
                            return@withContext false
                        }
                    }
                    for ((attempt, waitMillis) in listOf(400L, 700L, 1200L).withIndex()) {
                        if (result.isCompleted) return@withContext result.await()
                        if (callSessions[notificationId] != session || callPhases[notificationId] != "incoming") return@withContext false
                        // WhatsApp may replace the PendingIntent when it updates the call notification.
                        val current = activeNotifications.orEmpty().firstOrNull { eventKey(it) == notificationId }
                            ?: return@withContext false
                        val pending = callActions(current.notification).firstOrNull { it.first == "answer" }?.third
                            ?: return@withContext false
                        try {
                            if (Build.VERSION.SDK_INT >= 34) {
                                val options = android.app.ActivityOptions.makeBasic()
                                    .setPendingIntentBackgroundActivityStartMode(android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED)
                                pending.send(this@ClipShareNotificationListener, 0, null, null, null, null, options.toBundle())
                            } else pending.send()
                            Log.i(TAG, "Answer sent id=$notificationId attempt=${attempt + 1} elapsedMs=${android.os.SystemClock.elapsedRealtime() - started}")
                        } catch (expired: PendingIntent.CanceledException) {
                            Log.w(TAG, "Answer intent replaced id=$notificationId attempt=${attempt + 1}")
                        }
                        val confirmed = withTimeoutOrNull(waitMillis) { result.await() }
                        if (confirmed != null) return@withContext confirmed
                    }
                    Log.w(TAG, "Answer unconfirmed id=$notificationId elapsedMs=${android.os.SystemClock.elapsedRealtime() - started}")
                    false
                } finally {
                    status?.let { view -> if (view.isAttachedToWindow) runCatching { manager.removeView(view) } }
                }
            }
        } catch (error: Exception) {
            if (error is kotlinx.coroutines.CancellationException) throw error
            Log.w(TAG, "Answer failed id=$notificationId", error)
            false
        } finally {
            result.complete(false)
            answerRequests.remove(notificationId, result)
        }
    }

    /** KDE-style mute fallback for call notifications without a published mute PendingIntent. */
    private fun muteRinger(notificationId: String): Boolean {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        synchronized(this) {
            if (mutedRingerNotificationId == notificationId) return true
            mutedRingerNotificationId?.let(::restoreMutedRinger)
            val currentVolume = audio.getStreamVolume(AudioManager.STREAM_RING)
            if (currentVolume <= 0) return true
            previousRingerVolume = currentVolume
            mutedRingerNotificationId = notificationId
            getSharedPreferences("notification_sync", Context.MODE_PRIVATE).edit()
                .putInt("muted_ringer_restore_volume", currentVolume).putString("muted_ringer_notification", notificationId).commit()
            audio.setStreamVolume(AudioManager.STREAM_RING, 0, 0)
            restoreRingerTask?.let(mainHandler::removeCallbacks)
            val task = Runnable { restoreMutedRinger(notificationId) }
            restoreRingerTask = task
            mainHandler.postDelayed(task, 120_000L)
        }
        return true
    }

    private fun restoreMutedRinger(notificationId: String) {
        synchronized(this) {
            if (mutedRingerNotificationId != notificationId) return
            restoreRingerTask?.let(mainHandler::removeCallbacks)
            restoreRingerTask = null
            val priorVolume = previousRingerVolume ?: 0
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            // Do not overwrite a volume change the user made after muting from the notch.
            if (priorVolume > 0 && audio.getStreamVolume(AudioManager.STREAM_RING) == 0) {
                audio.setStreamVolume(AudioManager.STREAM_RING, priorVolume, 0)
            }
            previousRingerVolume = null
            mutedRingerNotificationId = null
            getSharedPreferences("notification_sync", Context.MODE_PRIVATE).edit()
                .remove("muted_ringer_restore_volume").remove("muted_ringer_notification").apply()
        }
    }

    private fun recoverInterruptedRingerMute() {
        val preferences = getSharedPreferences("notification_sync", Context.MODE_PRIVATE)
        val previous = preferences.getInt("muted_ringer_restore_volume", 0)
        if (previous > 0) {
            val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            if (audio.getStreamVolume(AudioManager.STREAM_RING) == 0) audio.setStreamVolume(AudioManager.STREAM_RING, previous, 0)
            preferences.edit().remove("muted_ringer_restore_volume").remove("muted_ringer_notification").apply()
        }
    }

    private fun callActions(notification: Notification): List<Triple<String, String, PendingIntent>> {
        @Suppress("DEPRECATION")
        val structured = listOf("answer" to "android.answerIntent", "decline" to "android.declineIntent", "end" to "android.hangUpIntent")
            .mapNotNull { (id, key) -> notification.extras.getParcelable<PendingIntent>(key)?.let { Triple(id, id, it) } }
        return (structured + notification.actions.orEmpty().mapNotNull { action ->
            val label = action.title?.toString()?.trim().orEmpty()
            val normalized = label.lowercase()
            val id = when {
                Regex("\\b(answer|accept|join)\\b").containsMatchIn(normalized) -> "answer"
                Regex("\\b(decline|reject)\\b").containsMatchIn(normalized) -> "decline"
                Regex("\\b(hang up|hangup|end call|disconnect|cancel call)\\b|^end$").containsMatchIn(normalized) -> "end"
                Regex("\\b(mute|silence)\\b").containsMatchIn(normalized) -> "mute"
                else -> return@mapNotNull null
            }
            val intent = action.actionIntent ?: return@mapNotNull null
            Triple(id, label.take(24), intent)
        }).distinctBy { it.first }
    }

    private fun isTelephonyCall(sbn: StatusBarNotification): Boolean {
        val notification = sbn.notification
        val packageName = sbn.packageName.lowercase()
        val knownPhonePackage = packageName in setOf(
            "com.android.phone", "com.android.server.telecom", "com.android.incallui",
            "com.google.android.dialer", "com.android.dialer", "com.samsung.android.incallui"
        ) || packageName.contains("telecom") || packageName.contains("incall")
        val extras = notification.extras
        val callStyle = extras.containsKey("android.callType") || extras.containsKey("android.callPerson")
        return notification.category == Notification.CATEGORY_CALL || callStyle ||
            (knownPhonePackage && (sbn.isOngoing || notification.fullScreenIntent != null || callActions(notification).isNotEmpty()))
    }

    private fun isCarrierCall(sbn: StatusBarNotification): Boolean {
        val pkg = sbn.packageName.lowercase()
        return pkg in setOf("com.android.phone", "com.android.server.telecom", "com.android.incallui",
            "com.google.android.dialer", "com.android.dialer", "com.samsung.android.incallui",
            "com.coloros.phone", "com.oplus.phone") || pkg.contains("telecom") || pkg.contains("incall")
    }

    private fun callDisplayName(personName: String, rawTitle: String, rawText: String, appName: String): String {
        val candidates = listOf(personName, rawTitle, rawText)
            .map { it.replace(Regex("(?i)^(whatsapp\\s+)?(incoming|outgoing|missed|ringing|ongoing|active)?\\s*(voice\\s+|video\\s+)?call(\\s+(from|with))?\\s*[:·-]?\\s*"), "").trim() }
            .filter { it.isNotBlank() && !it.equals(appName, true) && !it.equals("New notification", true) }
            .filterNot { Regex("(?i)^(incoming|outgoing|missed|ringing|ongoing|active)?\\s*(voice|video)?\\s*call(\\s+(from|with))?$|^(ringing|ongoing|in call|call in progress)$").matches(it) }
        return candidates.firstOrNull()?.take(100).orEmpty()
    }

    private fun eventKey(sbn: StatusBarNotification): String = sha256(sbn.key)
    private fun sha256(value: String) = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
        .joinToString("") { "%02x".format(it) }.take(32)

    private fun appIcon(packageName: String): String {
        return try {
            val drawable = packageManager.getApplicationIcon(packageName)
            val bitmap = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, 48, 48); drawable.draw(canvas)
            val output = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 80, output)
            Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP)
        } catch (_: Exception) { "" }
    }
}

/** Small persisted at-least-once outbox. It retries only queued events, not old notification history. */
object NotificationSyncOutbox {
    private const val KEY = "pending_events"
    private const val MAX_EVENTS = 120
    private val flushMutex = Mutex()
    @Synchronized fun enqueue(context: Context, event: JSONObject) {
        val prefs = context.getSharedPreferences("notification_sync", Context.MODE_PRIVATE)
        val current = try { JSONArray(prefs.getString(KEY, "[]")) } catch (_: Exception) { JSONArray() }
        val events = (0 until current.length()).mapNotNull { current.optJSONObject(it) }.toMutableList()
        val id = "${event.optString("originDeviceId")}:${event.optString("notificationId")}"
        // Coalesce update/removal events by stable ID while offline.
        events.removeAll { "${it.optString("originDeviceId")}:${it.optString("notificationId")}" == id }
        events.add(event)
        while (events.size > MAX_EVENTS) events.removeAt(0)
        prefs.edit().putString(KEY, JSONArray(events).toString()).apply()
    }

    @Synchronized fun enqueueRelay(context: Context, event: JSONObject, targets: Set<String>) {
        val copy = JSONObject(event.toString()).put("relayPending", true).put("targetIds", JSONArray(targets))
        enqueue(context, copy)
    }

    @Synchronized fun clear(context: Context) {
        context.getSharedPreferences("notification_sync", Context.MODE_PRIVATE).edit().putString(KEY, "[]").apply()
    }

    suspend fun relay(context: Context, event: JSONObject, originId: String, targetIds: Set<String> = emptySet()): Set<String> {
        val service = ClipSyncService.instance ?: return emptySet()
        val candidates = service.discoveryManager.peersList.value.orEmpty()
        val peers = PairingManager.trustedPeers(candidates)
            .filter { it.id != originId && (targetIds.isEmpty() || it.id in targetIds) }
        val accepted = mutableSetOf<String>()
        for (peer in peers) if (postToPeer(peer, event)) accepted.add(peer.id)
        return accepted
    }

    suspend fun flush(context: Context) = flushMutex.withLock {
        // Relaying a trusted peer's events must not depend on this device sharing its own notifications.
        val canShareOwn = NotificationSyncPreferences.enabled(context) && NotificationSyncPreferences.listenerAllowed(context)
        val prefs = context.getSharedPreferences("notification_sync", Context.MODE_PRIVATE)
        val events = try { JSONArray(prefs.getString(KEY, "[]")) } catch (_: Exception) { JSONArray() }
        if (events.length() == 0) return@withLock
        val pending = (0 until events.length()).mapNotNull { events.optJSONObject(it)?.let { item -> JSONObject(item.toString()) } }
            .sortedByDescending { it.optBoolean("callNotification") }
        val completed = mutableSetOf<String>()
        for (event in pending) {
            // A newer update/removal can replace this snapshot during a slow network send.
            val stillCurrent = synchronized(this) {
                val latest = JSONArray(prefs.getString(KEY, "[]"))
                (0 until latest.length()).any { latest.optJSONObject(it)?.toString() == event.toString() }
            }
            if (!stillCurrent) continue
            if (event.optBoolean("relayPending") || canShareOwn) {
                val sent = send(context, event)
                if (event.optString("packageName") == "com.whatsapp") Log.i("ClipShare_Notification", "WhatsApp delivery result=$sent role=${PairingManager.state.value.role} recipients=${PairingManager.state.value.peers.size} relay=${event.optBoolean("relayPending")}")
                if (sent) completed.add(event.toString())
            }
        }
        synchronized(this) {
            val latest = try { JSONArray(prefs.getString(KEY, "[]")) } catch (_: Exception) { JSONArray() }
            val remaining = (0 until latest.length()).mapNotNull { latest.optJSONObject(it) }
                .filterNot { it.toString() in completed || (!it.optBoolean("relayPending") && !NotificationSyncPreferences.enabled(context)) }
            prefs.edit().putString(KEY, JSONArray(remaining).toString()).apply()
        }
    }

    private suspend fun send(context: Context, event: JSONObject): Boolean = kotlinx.coroutines.withContext(Dispatchers.IO) {
        try {
            val state = PairingManager.state.value
            if (state.role == "unpaired") return@withContext true
            val service = ClipSyncService.instance
            val candidates = service?.discoveryManager?.peersList?.value.orEmpty()
            val path = "/api/notifications/event"
            val relayPending = event.optBoolean("relayPending")
            val body = JSONObject(event.toString())
            if (!relayPending) body.put("originDeviceId", service?.discoveryManager?.deviceId.orEmpty())
                .put("originDeviceName", service?.discoveryManager?.deviceName.orEmpty())
            val targets = event.optJSONArray("targetIds")?.let { array -> (0 until array.length()).map { array.optString(it) }.filter { it.isNotBlank() }.toSet() }.orEmpty()
            val recipients = PairingManager.trustedPeers(candidates).filter { it.id != body.optString("originDeviceId") && (targets.isEmpty() || it.id in targets) }
            // Members relay to the admin; only admins fan out to their currently reachable authorized peers.
            val actualRecipients = if (relayPending && state.role == "admin") recipients else if (state.role == "member") {
                val admin = candidates.firstOrNull { it.id == state.adminId }
                if (admin == null) return@withContext false
                listOf(admin)
            } else recipients
            if (actualRecipients.isEmpty()) return@withContext false
            var allAccepted = true
            for (peer in actualRecipients) {
                if (!postToPeer(peer, body, if (state.role == "admin") targets else emptySet())) allAccepted = false
            }
            allAccepted
        } catch (_: Exception) { false }
    }

    private fun postToPeer(peer: DevicePeer, event: JSONObject, targetIds: Set<String> = emptySet()): Boolean {
        val path = "/api/notifications/event"
        val conn = URL("http://${peer.host}:${peer.port}$path").openConnection() as HttpURLConnection
        return try {
            conn.requestMethod = "POST"; conn.connectTimeout = 1800; conn.readTimeout = 2600; conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            PairingManager.sign(peer.id, "POST", path).forEach { (key, value) -> conn.setRequestProperty(key, value) }
            val payload = event.toString().toByteArray(Charsets.UTF_8)
            conn.setRequestProperty("X-ClipShare-Content-Signature", PairingManager.signPayload(peer.id, payload))
            conn.outputStream.use { it.write(payload) }
            conn.responseCode in 200..299
        } catch (_: Exception) { false } finally { conn.disconnect() }
    }
}

object MirroredNotificationStore {
    fun apply(context: Context, event: JSONObject, sourceDeviceId: String, sourceName: String) {
        val id = event.optString("notificationId")
        if (id.isBlank()) return
        if (event.optString("action") == "dismiss") {
            if (sourceDeviceId == ClipSyncService.instance?.discoveryManager?.deviceId) ClipShareNotificationListener.instance?.dismissOriginal(id)
            return
        }
        val androidId = ("$sourceDeviceId:$id".hashCode() and 0x7fffffff).coerceAtLeast(1)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        if (event.optString("action") == "remove") { manager.cancel(androidId); return }
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            android.app.NotificationChannel("clipshare_mirrored_notifications", "Synced notifications", android.app.NotificationManager.IMPORTANCE_DEFAULT)
        )
        val content = if (event.optString("title") == "New notification") event.optString("message") else event.optString("message")
        val notification = androidx.core.app.NotificationCompat.Builder(context, "clipshare_mirrored_notifications")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle("${event.optString("appName", "App")} · ${event.optString("title", "Notification")}")
            .setContentText("${sourceName}: $content")
            .setStyle(androidx.core.app.NotificationCompat.BigTextStyle().bigText("$sourceName · ${event.optString("message")}"))
            .setOnlyAlertOnce(true).setAutoCancel(true)
            .setGroup("clipshare-${sourceDeviceId.take(24)}")
            .build()
        manager.notify(androidId, notification)
    }
}

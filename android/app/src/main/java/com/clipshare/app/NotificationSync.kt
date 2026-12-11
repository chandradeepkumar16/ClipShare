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
    private val activeCallStartedAt = ConcurrentHashMap<String, Long>()
    private val knownCallPhases = ConcurrentHashMap<String, String>()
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
        val excluded = sbn.packageName in NotificationSyncPreferences.excluded(this)
        val groupSummary = notification.flags and Notification.FLAG_GROUP_SUMMARY != 0
        // Group summaries aggregate child notifications. Forwarding both produces duplicate desktop entries.
        if (groupSummary) {
            if (sbn.packageName == "com.whatsapp") Log.i(TAG, "Skip WhatsApp group summary ($source); individual notification is forwarded")
            return
        }
        if (!NotificationSyncPreferences.enabled(this) || sbn.packageName == packageName ||
            sbn.isOngoing && notification.flags and Notification.FLAG_FOREGROUND_SERVICE != 0 && !isTelephonyCall || excluded) {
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
        val previousNotification = postedNotifications[eventId]
        val rawTitle = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val rawText = listOf(Notification.EXTRA_BIG_TEXT, Notification.EXTRA_TEXT)
            .mapNotNull { extras.getCharSequence(it)?.toString() }.joinToString(" ")
        val availableCallActions = callActions(notification)
        val callLike = isTelephonyCall ||
            (sbn.packageName == "com.whatsapp" && (availableCallActions.isNotEmpty() ||
                listOf(rawTitle, rawText).any { it.contains("call", ignoreCase = true) || it.contains("ringing", ignoreCase = true) }))
        val text = "$rawTitle $rawText"
        val callType = extras.takeIf { it.containsKey("android.callType") }?.getInt("android.callType", 0) ?: 0
        val previousPhase = knownCallPhases[eventId]
        val explicitActiveText = Regex("(?i)\\b(connected|in call|on call|talking|call in progress)\\b").containsMatchIn(text)
        // Notification wording such as "calling" is not a reliable direction signal: some
        // incoming-call notifications use it too. Prefer the actual CallStyle/actions.
        val explicitOutgoingText = Regex("(?i)\\b(outgoing call|dialing|ringback|placing call)\\b").containsMatchIn(text)
        val explicitIncomingText = Regex("(?i)\\b(incoming|ringing|call from|is calling you)\\b").containsMatchIn(text)
        val hasIncomingCallAction = availableCallActions.any { it.first == "answer" || it.first == "decline" }
        val callPhase = when {
            !callLike -> ""
            Regex("(?i)\\b(missed|ended|declined|rejected|disconnected)\\b").containsMatchIn(text) -> "ended"
            explicitActiveText -> "active"
            previousPhase == "active" -> "active"
            // Answer/decline actions and CALL_TYPE_INCOMING are authoritative even when the
            // app's body says "calling". This keeps decline available for WhatsApp incoming calls.
            hasIncomingCallAction || callType == 1 || explicitIncomingText -> "incoming"
            explicitOutgoingText -> "outgoing"
            // Android CallStyle marks callType=2 as an ongoing call. Start the live timer from
            // this platform state; textual "calling" alone remains in the connecting phase.
            callType == 2 -> "active"
            previousPhase == "outgoing" -> "outgoing"
            else -> "incoming"
        }
        if (callPhase == "active") activeCallStartedAt.putIfAbsent(eventId, System.currentTimeMillis())
        else activeCallStartedAt.remove(eventId)
        if (callLike && callPhase != "ended") knownCallPhases[eventId] = callPhase
        else { activeCallStartedAt.remove(eventId); knownCallPhases.remove(eventId) }
        postedNotifications[eventId] = sbn
        val callActions = if (!callLike || callPhase == "ended") emptyList() else availableCallActions.filter {
            callPhase == "incoming" || it.first !in setOf("answer", "decline")
        }
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val actionMetadata = callActions.map {
            val label = if (callPhase == "incoming" && it.first == "end") "Decline" else it.second
            JSONObject().put("id", it.first).put("label", label)
        }.toMutableList()
        if (callLike && callPhase != "ended" && callActions.none { it.first == "mute" }) {
            val muted = callPhase != "incoming" && audio.isMicrophoneMute
            actionMetadata.add(JSONObject().put("id", if (muted) "unmute" else "mute")
                .put("label", if (callPhase == "incoming") "Mute ringer" else if (muted) "Unmute mic" else "Mute mic"))
        } else if (callLike && callPhase != "ended") {
            actionMetadata.replaceAll { item ->
                if (item.optString("id") == "mute" && callPhase != "incoming") item.put("label", "Mute mic")
                else if (item.optString("id") == "mute") item.put("label", "Mute ringer") else item
            }
        }
        val phoneControlGranted = checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) == PackageManager.PERMISSION_GRANTED
        if (callLike && callPhase != "ended" && isCarrierCall(sbn) && phoneControlGranted) {
            if (callPhase == "incoming" && actionMetadata.none { it.optString("id") == "answer" }) {
                actionMetadata.add(JSONObject().put("id", "answer").put("label", "Answer"))
            }
            if (actionMetadata.none { it.optString("id") == "end" }) actionMetadata.add(JSONObject().put("id", "end").put("label", "End call"))
        }
        val callDisplayName = if (privateContent) "" else callDisplayName(rawTitle, rawText, appName)
        val event = JSONObject()
            .put("action", "upsert").put("notificationId", eventId)
            .put("packageName", sbn.packageName).put("appName", appName.take(100))
            .put("title", title).put("message", message)
            .put("timestamp", System.currentTimeMillis()).put("revision", sbn.postTime)
            .put("groupKey", sbn.groupKey ?: "").put("groupSummary", notification.flags and Notification.FLAG_GROUP_SUMMARY != 0)
            .put("ongoing", sbn.isOngoing).put("clearable", sbn.isClearable)
            .put("callNotification", callLike)
            .put("callPhase", callPhase)
            .put("callStartedAt", activeCallStartedAt[eventId] ?: 0L)
            .put("callDisplayName", callDisplayName)
            .put("callActions", JSONArray(actionMetadata))
            .put("appIcon", appIcon(sbn.packageName))
            .put("targetIds", JSONArray(NotificationSyncPreferences.targets(this)))
        NotificationSyncOutbox.enqueue(this, event)
        scope.launch { NotificationSyncOutbox.flush(this@ClipShareNotificationListener) }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification, rankingMap: RankingMap, reason: Int) {
        val id = eventKey(sbn)
        restoreMutedRinger(id)
        if (!NotificationSyncPreferences.enabled(this) || sbn.packageName == packageName || sbn.packageName in NotificationSyncPreferences.excluded(this)) return
        sourceKeys.remove(id)
        postedNotifications.remove(id)
        activeCallStartedAt.remove(id); knownCallPhases.remove(id)
        NotificationSyncOutbox.enqueue(this, JSONObject().put("action", "remove").put("notificationId", id)
            .put("packageName", sbn.packageName).put("timestamp", System.currentTimeMillis())
            .put("targetIds", JSONArray(NotificationSyncPreferences.targets(this))))
    }

    override fun onDestroy() {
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
    internal fun performCallAction(notificationId: String, requestedAction: String): Boolean {
        if (requestedAction !in setOf("answer", "decline", "mute", "unmute", "end")) return false
        val sbn = postedNotifications[notificationId]
            ?: activeNotifications.orEmpty().firstOrNull { eventKey(it) == notificationId }
            ?: return false
        val notification = sbn.notification
        val availableCallActions = callActions(notification)
        val callLike = isTelephonyCall(sbn) ||
            (sbn.packageName == "com.whatsapp" && (availableCallActions.isNotEmpty() || listOf(
                notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty(),
                notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty(),
                notification.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
            ).any { it.contains("call", ignoreCase = true) || it.contains("ringing", ignoreCase = true) }))
        if (!callLike) return false
        val action = availableCallActions.firstOrNull { it.first == requestedAction }
        val phase = knownCallPhases[notificationId] ?: "incoming"
        if (requestedAction == "mute" && action == null) {
            return if (phase == "incoming") muteRinger(notificationId) else setMicrophoneMuted(notificationId, true)
        }
        if (requestedAction == "unmute" && action == null) return setMicrophoneMuted(notificationId, false)
        if (requestedAction == "answer" && action == null) {
            if (!isCarrierCall(sbn) || checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) return false
            return try {
                @Suppress("DEPRECATION")
                (getSystemService(Context.TELECOM_SERVICE) as android.telecom.TelecomManager).acceptRingingCall()
                true
            } catch (error: Exception) {
                Log.w(TAG, "Android did not allow answering this call", error)
                false
            }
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
        return try {
            action.third.send()
            mainHandler.postDelayed({
                val latest = activeNotifications.orEmpty().firstOrNull { eventKey(it) == notificationId }
                if (latest != null) capturePostedNotification(latest, "call-action-refresh")
            }, 450L)
            true
        } catch (error: PendingIntent.CanceledException) {
            Log.w(TAG, "Call action expired for $notificationId", error); false
        } catch (error: Exception) {
            Log.w(TAG, "Call action failed for $notificationId", error); false
        }
    }

    private fun setMicrophoneMuted(notificationId: String, muted: Boolean): Boolean = try {
        val audio = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        audio.isMicrophoneMute = muted
        val applied = audio.isMicrophoneMute == muted
        if (applied) {
            postedNotifications[notificationId]?.let { current ->
                mainHandler.post { capturePostedNotification(current, "call-mute-updated") }
            }
        }
        applied
    } catch (error: Exception) {
        Log.w(TAG, "Android did not allow changing microphone mute state", error)
        false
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

    internal fun refreshActiveCallNotifications() {
        activeNotifications.orEmpty().filter(::isTelephonyCall).forEach { capturePostedNotification(it, "call-control-permission") }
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

    private fun callActions(notification: Notification): List<Triple<String, String, PendingIntent>> =
        notification.actions.orEmpty().mapNotNull { action ->
            val label = action.title?.toString()?.trim().orEmpty()
            val normalized = label.lowercase()
            val id = when {
                Regex("\\b(answer|accept|join|pick up)\\b").containsMatchIn(normalized) -> "answer"
                Regex("\\b(decline|reject)\\b").containsMatchIn(normalized) -> "decline"
                Regex("\\b(hang up|end call|disconnect)\\b|^end$").containsMatchIn(normalized) -> "end"
                Regex("\\bunmute\\b").containsMatchIn(normalized) -> "unmute"
                Regex("\\b(mute|silence)\\b").containsMatchIn(normalized) -> "mute"
                else -> return@mapNotNull null
            }
            val intent = action.actionIntent ?: return@mapNotNull null
            Triple(id, label.take(24), intent)
        }.distinctBy { it.first }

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

    private fun callDisplayName(rawTitle: String, rawText: String, appName: String): String {
        val candidates = listOf(rawTitle, rawText)
            .map { it.replace(Regex("(?i)^(whatsapp\\s+)?(incoming|outgoing|missed|ringing|ongoing|active)?\\s*(voice\\s+|video\\s+)?call(\\s+(from|with))?\\s*[:·-]?\\s*"), "").trim() }
            .filter { it.isNotBlank() && !it.equals(appName, true) && !it.equals("New notification", true) }
            .filterNot { Regex("(?i)^(incoming|outgoing|missed|ringing|ongoing|active)?\\s*(voice|video)?\\s*call(\\s+(from|with))?$|^(ringing|ongoing|in call|call in progress)$").matches(it) }
        return candidates.firstOrNull()?.take(100).orEmpty()
    }

    private fun eventKey(sbn: StatusBarNotification): String = sha256("${sbn.packageName}\n${sbn.tag.orEmpty()}\n${sbn.id}")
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
        val completed = mutableSetOf<String>()
        for (event in pending) {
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

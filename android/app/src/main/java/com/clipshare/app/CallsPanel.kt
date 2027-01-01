package com.clipshare.app

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject

/** Uses already-consented sync events; never reads Android's restricted call log. */
object LocalCallHistory {
    private val revision = MutableStateFlow(0)
    @Synchronized fun record(context: Context,event: JSONObject) {
        val prefs=context.getSharedPreferences("nearbind_call_activity",Context.MODE_PRIVATE)
        val old=try{JSONArray(prefs.getString("items","[]"))}catch(_:Exception){JSONArray()}
        val items=(0 until old.length()).mapNotNull{old.optJSONObject(it)}.toMutableList()
        val id=event.optString("notificationId");val latest=items.firstOrNull{it.optString("notificationId")==id}
        val startsNew=event.optString("action")!="remove" && event.optString("callPhase") in setOf("incoming","outgoing","connecting") && latest?.optString("callPhase") in setOf("ended","missed","declined")
        val existing=if(startsNew)null else latest
        val copy=if(event.optString("action")=="remove") JSONObject(existing?.toString()?:event.toString()).put("callPhase","ended") else JSONObject(event.toString())
        copy.put("timestamp",event.optLong("timestamp",System.currentTimeMillis()))
        if(existing!=null)items.remove(existing)
        items.add(0,copy)
        prefs.edit().putString("items",JSONArray(items.take(50)).toString()).apply();revision.value++
    }
    fun updates()=revision
    fun read(context:Context):List<JSONObject> {
        val data=try{JSONArray(context.getSharedPreferences("nearbind_call_activity",Context.MODE_PRIVATE).getString("items","[]"))}catch(_:Exception){JSONArray()}
        return (0 until data.length()).mapNotNull{data.optJSONObject(it)}
    }
    fun clear(context:Context) {context.getSharedPreferences("nearbind_call_activity",Context.MODE_PRIVATE).edit().clear().apply();revision.value++}
}

@Composable fun CallsPanel(onSetup:()->Unit) {
    val context=LocalContext.current
    val revision by LocalCallHistory.updates().collectAsState()
    val calls=remember(revision){LocalCallHistory.read(context)}
    Column(verticalArrangement=Arrangement.spacedBy(12.dp)) {
        Text("Calls from this phone",color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold)
        Text("Call sync follows your notification privacy and device settings. Caller details depend on phone permissions and the calling app.",color=ConnectedHome.Muted)
        Row {OutlinedButton(onClick=onSetup){Text("Call sync & permissions")};TextButton(onClick={LocalCallHistory.clear(context)}){Text("Clear history")}}
        if(calls.isEmpty())Text("Incoming and recent call activity will appear here when call sync is enabled.",color=ConnectedHome.Muted)
        calls.forEach { call ->
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(ConnectedHome.Surface).padding(16.dp),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                Text(call.optString("callDisplayName").ifBlank{call.optString("title","Phone call")},color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold)
                Text(listOf(call.optString("appName","Phone"),call.optString("callPhase","Recent"),java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.SHORT,java.text.DateFormat.SHORT).format(java.util.Date(call.optLong("timestamp")))).joinToString(" · "),color=ConnectedHome.Muted)
            }
        }
    }
}

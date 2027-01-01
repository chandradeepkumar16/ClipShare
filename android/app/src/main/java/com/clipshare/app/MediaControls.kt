package com.clipshare.app

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONObject

fun parseMediaState(json: JSONObject): MediaState {
    val sessions=json.optJSONArray("sessions")
    return MediaState(
        hasMedia=json.optBoolean("hasMedia"),playing=json.optBoolean("playing"),status=json.optString("status","Idle"),
        title=json.optString("title"),artist=json.optString("artist"),app=json.optString("app"),
        sessionId=json.optString("sessionId"),sourceType=json.optString("sourceType"),
        currentTime=json.optDouble("currentTime",0.0).coerceAtLeast(0.0),duration=json.optDouble("duration",0.0).coerceAtLeast(0.0),
        playbackRate=json.optDouble("playbackRate",1.0),volume=json.optInt("volume",100).coerceIn(0,100),muted=json.optBoolean("muted"),
        canSeek=json.optBoolean("canSeek"),canNextPrev=json.optBoolean("canNextPrev",true),canControlVolume=json.optBoolean("canControlVolume",true),
        artworkUrl=json.optString("artworkUrl"),artworkBase64=json.optString("artworkBase64"),updated=json.optLong("updated"),
        extensionConnected=json.optBoolean("extensionConnected"),
        sessions=(0 until (sessions?.length()?:0)).mapNotNull { i -> sessions?.optJSONObject(i)?.let { MediaSessionOption(it.optString("sessionId"),it.optString("title"),it.optString("browserOrApp",it.optString("app"))) } }
    )
}

fun mediaPosition(state: MediaState, now: Long = System.currentTimeMillis()): Double {
    val elapsed=if(state.playing) (now-state.receivedAt).coerceAtLeast(0)/1000.0*state.playbackRate else 0.0
    return (state.currentTime+elapsed).coerceIn(0.0,state.duration.coerceAtLeast(0.0))
}
private fun timeLabel(value: Double): String { val seconds=value.toInt().coerceAtLeast(0);return "%d:%02d".format(seconds/60,seconds%60) }

@Composable
fun MediaControlsPanel(media: MediaState, desktops: List<DesktopTargetOption>, selectedDesktop: String?, onDesktop: (String) -> Unit, onCommand: (MediaCommand) -> Unit) {
    var artwork by remember { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(media.artworkUrl,media.artworkBase64) {
        artwork=null
        artwork=withContext(Dispatchers.IO) { try {
            val bytes=if(media.artworkBase64.isNotEmpty()) Base64.decode(media.artworkBase64,Base64.DEFAULT) else if(media.artworkUrl.startsWith("https://")) {
                val connection=java.net.URL(media.artworkUrl).openConnection().apply { connectTimeout=2000;readTimeout=2000 }
                connection.getInputStream().use { input -> val output=java.io.ByteArrayOutputStream();val buffer=ByteArray(8192);var total=0;while(total<2*1024*1024){val count=input.read(buffer,0,minOf(buffer.size,2*1024*1024-total));if(count<0)break;output.write(buffer,0,count);total+=count};output.toByteArray() }
            } else null
            bytes?.let { BitmapFactory.decodeByteArray(it,0,it.size,BitmapFactory.Options().apply { inSampleSize=2 })?.asImageBitmap() }
        }catch(_:Exception){null} }
    }
    var position by remember { mutableDoubleStateOf(0.0) }
    var dragging by remember { mutableStateOf(false) }
    LaunchedEffect(media) { while(true) { if(!dragging)position=mediaPosition(media);delay(500) } }
    var volume by remember(media.volume) { mutableFloatStateOf(media.volume.toFloat()) }
    var sourcesOpen by remember { mutableStateOf(false) }
    var desktopOpen by remember { mutableStateOf(false) }
    fun command(action:String,value:Double?=null,position:Double?=null) = onCommand(MediaCommand(action,value,position,media.sessionId))
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(14.dp)) {
        Box {
            OutlinedButton(onClick={desktopOpen=true},enabled=desktops.isNotEmpty()) { Text("Computer: "+(desktops.firstOrNull{it.id==selectedDesktop}?.name?:"Choose device")) }
            DropdownMenu(expanded=desktopOpen,onDismissRequest={desktopOpen=false},containerColor=ConnectedHome.Surface) {
                desktops.forEach { d->DropdownMenuItem(text={Text(d.name)},onClick={desktopOpen=false;onDesktop(d.id)}) }
            }
        }
        if(!media.hasMedia) {
            Text("Play media on your connected computer",color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold)
            Text("For browser video details and controls, enable the Nearbind Media Bridge extension on that computer.",color=ConnectedHome.Muted)
        } else {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(ConnectedHome.Surface).padding(18.dp),verticalArrangement=Arrangement.spacedBy(14.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(14.dp)) {
                    artwork?.let { Image(it,contentDescription="Media artwork",modifier=Modifier.size(64.dp).clip(RoundedCornerShape(10.dp))) }
                    Column(Modifier.weight(1f)) {
                        Text(media.title,color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold,fontSize=17.sp)
                        Text(media.artist.ifBlank{media.app},color=ConnectedHome.Muted,fontSize=13.sp)
                    }
                }
                Box {
                    TextButton(onClick={sourcesOpen=true},enabled=media.sessions.size>1) { Text("Source: ${media.app} ▾") }
                    DropdownMenu(expanded=sourcesOpen,onDismissRequest={sourcesOpen=false},containerColor=ConnectedHome.Surface) {
                        media.sessions.forEach { s->DropdownMenuItem(text={Text("${s.app} · ${s.title}")},onClick={sourcesOpen=false;onCommand(MediaCommand("select_session",sessionId=s.sessionId))}) }
                    }
                }
                Slider(value=position.toFloat().coerceIn(0f,media.duration.toFloat().coerceAtLeast(1f)),onValueChange={dragging=true;position=it.toDouble()},onValueChangeFinished={command("seek_to",position=position);dragging=false},valueRange=0f..media.duration.toFloat().coerceAtLeast(1f),enabled=media.canSeek&&media.duration>0)
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) { Text(timeLabel(position),color=ConnectedHome.Muted);Text(timeLabel(media.duration),color=ConnectedHome.Muted) }
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceEvenly,verticalAlignment=Alignment.CenterVertically) {
                    TextButton(onClick={command("seek_-10")},enabled=media.canSeek){Text("−10")}
                    TextButton(onClick={command("prev")},enabled=media.canNextPrev){Text("|◀")}
                    Button(onClick={command("playpause")}){Text(if(media.playing)"Pause" else "Play")}
                    TextButton(onClick={command("next")},enabled=media.canNextPrev){Text("▶|")}
                    TextButton(onClick={command("seek_10")},enabled=media.canSeek){Text("+10")}
                }
                Row(verticalAlignment=Alignment.CenterVertically) {
                    TextButton(onClick={command("toggle_mute")}){Text(if(media.muted)"Unmute" else "Mute")}
                    Slider(value=volume,onValueChange={volume=it},onValueChangeFinished={command("set_media_volume",value=volume/100.0)},valueRange=0f..100f,enabled=media.canControlVolume,modifier=Modifier.weight(1f))
                    Text("${volume.toInt()}%",color=ConnectedHome.Muted)
                }
                Text(if(media.sourceType=="audio")"Windows audio fallback · enable the browser bridge for seeking and artwork." else "${media.status} · controls shared with Windows and the Notch",color=ConnectedHome.Muted,fontSize=12.sp)
            }
        }
    }
}

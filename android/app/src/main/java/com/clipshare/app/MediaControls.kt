package com.clipshare.app

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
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
private fun MediaSlider(value: Float, range: ClosedFloatingPointRange<Float>, enabled: Boolean, onChange: (Float) -> Unit, onFinished: (Float) -> Unit) {
    val currentChange by rememberUpdatedState(onChange)
    val currentFinished by rememberUpdatedState(onFinished)
    Canvas(Modifier.fillMaxWidth().height(36.dp)
        .pointerInput(enabled, range) {
            if (enabled) detectTapGestures(onTap = { offset ->
                val selected = range.start + (offset.x / size.width).coerceIn(0f, 1f) * (range.endInclusive - range.start)
                currentChange(selected)
                currentFinished(selected)
            })
        }
        .pointerInput(enabled, range) {
            var selected = value
            if (enabled) detectDragGestures(
                onDragStart = { offset -> selected = range.start + (offset.x / size.width).coerceIn(0f, 1f) * (range.endInclusive - range.start); currentChange(selected) },
                onDragEnd = { currentFinished(selected) },
                onDrag = { change, _ ->
                    selected = range.start + (change.position.x / size.width).coerceIn(0f, 1f) * (range.endInclusive - range.start)
                    currentChange(selected)
                    change.consume()
                }
            )
        }
    ) {
        val fraction = ((value - range.start) / (range.endInclusive - range.start).coerceAtLeast(0.001f)).coerceIn(0f, 1f)
        val radius = 8.dp.toPx()
        val trackHeight = 5.dp.toPx()
        val trackStart = radius
        val trackWidth = size.width - radius * 2
        val trackTop = (size.height - trackHeight) / 2
        drawRoundRect(ConnectedHome.Border, topLeft = androidx.compose.ui.geometry.Offset(trackStart, trackTop), size = androidx.compose.ui.geometry.Size(trackWidth, trackHeight), cornerRadius = CornerRadius(trackHeight / 2))
        if (fraction > 0f) drawRoundRect(ConnectedHome.Blue.copy(alpha = if (enabled) 1f else .45f), topLeft = androidx.compose.ui.geometry.Offset(trackStart, trackTop), size = androidx.compose.ui.geometry.Size(trackWidth * fraction, trackHeight), cornerRadius = CornerRadius(trackHeight / 2))
        drawCircle(ConnectedHome.Blue.copy(alpha = if (enabled) 1f else .45f), radius = radius, center = androidx.compose.ui.geometry.Offset(trackStart + trackWidth * fraction, size.height / 2))
    }
}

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
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(18.dp)) {
        Box {
            OutlinedButton(onClick={desktopOpen=true},enabled=desktops.isNotEmpty(),modifier=Modifier.fillMaxWidth()) {
                Text("Playing on  ${desktops.firstOrNull{it.id==selectedDesktop}?.name?:"Choose computer"}",maxLines=1,overflow=TextOverflow.Ellipsis)
                Spacer(Modifier.weight(1f))
                Text("▾")
            }
            DropdownMenu(expanded=desktopOpen,onDismissRequest={desktopOpen=false},containerColor=ConnectedHome.Surface) {
                desktops.forEach { d->DropdownMenuItem(text={Text(d.name)},onClick={desktopOpen=false;onDesktop(d.id)}) }
            }
        }
        if(!media.hasMedia) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(ConnectedHome.Surface).padding(22.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Text("Nothing playing yet",color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold,fontSize=18.sp)
                Text("Start audio or video on your connected computer. For browser controls, enable the Nearbind Media Bridge extension there.",color=ConnectedHome.Muted,fontSize=13.sp)
            }
        } else {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(ConnectedHome.Surface).padding(20.dp),verticalArrangement=Arrangement.spacedBy(20.dp)) {
                Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(14.dp)) {
                    Box(Modifier.size(72.dp).clip(RoundedCornerShape(14.dp)).background(ConnectedHome.Border),contentAlignment=Alignment.Center) {
                        if(artwork!=null) Image(artwork!!,contentDescription="Media artwork",modifier=Modifier.fillMaxSize())
                        else Text("♫",color=ConnectedHome.Blue,fontSize=29.sp)
                    }
                    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)) {
                        Text(media.title.ifBlank { "Now playing" },color=ConnectedHome.Ink,fontWeight=FontWeight.SemiBold,fontSize=17.sp,maxLines=2,overflow=TextOverflow.Ellipsis,lineHeight=22.sp)
                        Text(media.artist.ifBlank{media.app},color=ConnectedHome.Muted,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                }
                Box {
                    TextButton(onClick={sourcesOpen=true},enabled=media.sessions.size>1,contentPadding=PaddingValues(0.dp)) {
                        Text("${media.app.ifBlank { "Media source" }}${if(media.sessions.size>1) "  ▾" else ""}",maxLines=1,overflow=TextOverflow.Ellipsis)
                    }
                    DropdownMenu(expanded=sourcesOpen,onDismissRequest={sourcesOpen=false},containerColor=ConnectedHome.Surface) {
                        media.sessions.forEach { s->DropdownMenuItem(text={Text("${s.app} · ${s.title}",maxLines=2,overflow=TextOverflow.Ellipsis)},onClick={sourcesOpen=false;onCommand(MediaCommand("select_session",sessionId=s.sessionId))}) }
                    }
                }
                Column(verticalArrangement=Arrangement.spacedBy(0.dp)) {
                    MediaSlider(value=position.toFloat().coerceIn(0f,media.duration.toFloat().coerceAtLeast(1f)),onChange={dragging=true;position=it.toDouble()},onFinished={command("seek_to",position=it.toDouble());dragging=false},range=0f..media.duration.toFloat().coerceAtLeast(1f),enabled=media.canSeek&&media.duration>0)
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween) { Text(timeLabel(position),color=ConnectedHome.Muted,fontSize=12.sp);Text(timeLabel(media.duration),color=ConnectedHome.Muted,fontSize=12.sp) }
                }
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(4.dp),verticalAlignment=Alignment.CenterVertically) {
                    TextButton(onClick={command("seek_-10")},enabled=media.canSeek,modifier=Modifier.weight(1f),contentPadding=PaddingValues(0.dp)){Text("−10",maxLines=1)}
                    TextButton(onClick={command("prev")},enabled=media.canNextPrev,modifier=Modifier.weight(1f),contentPadding=PaddingValues(0.dp)){Text("⏮",maxLines=1)}
                    Button(onClick={command("playpause")},modifier=Modifier.weight(1.5f),contentPadding=PaddingValues(horizontal=4.dp)){Text(if(media.playing)"Pause" else "Play",maxLines=1)}
                    TextButton(onClick={command("next")},enabled=media.canNextPrev,modifier=Modifier.weight(1f),contentPadding=PaddingValues(0.dp)){Text("⏭",maxLines=1)}
                    TextButton(onClick={command("seek_10")},enabled=media.canSeek,modifier=Modifier.weight(1f),contentPadding=PaddingValues(0.dp)){Text("+10",maxLines=1)}
                }
                HorizontalDivider(color=ConnectedHome.Border)
                Column(verticalArrangement=Arrangement.spacedBy(4.dp)) {
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                        Text("Volume",color=ConnectedHome.Ink,fontWeight=FontWeight.Medium,fontSize=14.sp,modifier=Modifier.weight(1f))
                        Text("${volume.toInt()}%",color=ConnectedHome.Muted,fontSize=12.sp)
                    }
                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                        OutlinedButton(onClick={command(if(media.muted)"unmute" else "mute")},enabled=media.canControlVolume,contentPadding=PaddingValues(horizontal=10.dp),modifier=Modifier.width(90.dp)) { Text(if(media.muted)"Unmute" else "Mute",maxLines=1,fontSize=12.sp) }
                        Box(Modifier.weight(1f)) { MediaSlider(value=volume,onChange={volume=it},onFinished={command("set_media_volume",value=it/100.0)},range=0f..100f,enabled=media.canControlVolume) }
                    }
                }
                Text(if(media.sourceType=="audio")"Windows audio · enable the browser bridge for artwork and seeking" else if(media.playing)"Playing on ${media.app}" else "Paused on ${media.app}",color=ConnectedHome.Muted,fontSize=12.sp,maxLines=2)
            }
        }
    }
}

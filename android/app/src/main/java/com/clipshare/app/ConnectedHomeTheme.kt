package com.clipshare.app

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.runtime.Composable
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Appearance tokens and saved theme preference only. No networking or permission behavior. */
internal object ConnectedHome {
    var isDark by mutableStateOf(false)
        private set
    private var loaded = false
    fun load(context: android.content.Context) {
        if (!loaded) {
            isDark = context.getSharedPreferences("nearbind_appearance", 0).getBoolean("dark", true)
            loaded = true
        }
    }
    fun toggle(context: android.content.Context) {
        isDark = !isDark
        context.getSharedPreferences("nearbind_appearance", 0).edit().putBoolean("dark", isDark).apply()
    }
    val Canvas get() = if (isDark) Color(0xFF05070D) else Color(0xFFFAF9F7)
    val Surface get() = if (isDark) Color(0xFF0F1420) else Color.White
    val Ink get() = if (isDark) Color(0xFFF5F5F7) else Color(0xFF171B29)
    val Muted get() = if (isDark) Color(0xFF94A3B8) else Color(0xFF626979)
    val Border get() = if (isDark) Color(0xFF343E52) else Color(0xFFE2E5ED)
    val Blue get() = if (isDark) Color(0xFF0A84FF) else Color(0xFF073BEE)
    val Tint get() = if (isDark) Color(0xFF14243B) else Color(0xFFEEF2FF)
    val Scheme get() = if (isDark) darkColorScheme(primary = Blue, onPrimary = Color(0xFF101B36),
        primaryContainer = Tint, onPrimaryContainer = Blue, background = Canvas, onBackground = Ink,
        surface = Surface, onSurface = Ink, surfaceVariant = Border, onSurfaceVariant = Muted,
        outline = Muted, outlineVariant = Border, secondary = Blue,
        secondaryContainer = Tint, onSecondaryContainer = Blue)
        else lightColorScheme(primary = Blue, onPrimary = Color.White,
        primaryContainer = Tint, onPrimaryContainer = Blue,
        background = Canvas, onBackground = Ink, surface = Surface, onSurface = Ink,
        surfaceVariant = Color(0xFFF0F1F5), onSurfaceVariant = Muted,
        outline = Color(0xFF7B8292), outlineVariant = Border,
        secondary = Blue, secondaryContainer = Tint, onSecondaryContainer = Blue)
}

@Composable
internal fun NearBindTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    remember(context.applicationContext) { ConnectedHome.load(context.applicationContext); true }
    val view = LocalView.current
    val dark = ConnectedHome.isDark
    SideEffect {
        var owner: android.content.Context? = context
        while (owner is android.content.ContextWrapper && owner !is android.app.Activity) owner = owner.baseContext
        (owner as? android.app.Activity)?.let { activity ->
            activity.window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(ConnectedHome.Canvas.toArgb()))
            activity.window.statusBarColor = ConnectedHome.Canvas.toArgb()
            activity.window.navigationBarColor = ConnectedHome.Canvas.toArgb()
            androidx.core.view.WindowCompat.getInsetsController(activity.window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
    }
    MaterialTheme(colorScheme = ConnectedHome.Scheme, content = content)
}

@Composable
internal fun ConnectedDeviceChip(name: String, icon: ImageVector, selected: Boolean, onClick: () -> Unit) {
    Column(
        Modifier.width(88.dp).heightIn(min = 84.dp).clip(RoundedCornerShape(18.dp))
            .background(if (selected) ConnectedHome.Tint else ConnectedHome.Surface)
            .border(1.dp, if (selected) ConnectedHome.Blue else ConnectedHome.Border, RoundedCornerShape(18.dp))
            .clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Icon(icon, contentDescription = null, tint = if (selected) ConnectedHome.Blue else ConnectedHome.Ink,
            modifier = Modifier.size(24.dp))
        Text(name, color = if (selected) ConnectedHome.Blue else ConnectedHome.Ink, fontSize = 11.sp,
            fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun ConnectedAction(label: String, icon: ImageVector, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Row(modifier.heightIn(min = 56.dp).clip(RoundedCornerShape(14.dp))
        .background(ConnectedHome.Surface).border(1.dp, ConnectedHome.Border, RoundedCornerShape(14.dp))
        .clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        Icon(icon, contentDescription = null, tint = ConnectedHome.Blue, modifier = Modifier.size(20.dp))
        Text(label, color = ConnectedHome.Ink, fontWeight = FontWeight.Medium, fontSize = 12.sp,
            maxLines = 2, modifier = Modifier.weight(1f), overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun CompactHomeTool(
    label: String,
    fullLabel: String,
    icon: ImageVector,
    expanded: Boolean,
    modifier: Modifier = Modifier,
    attention: Boolean = false,
    onClick: () -> Unit
) {
    Row(
        modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(12.dp))
            .background(if (expanded) ConnectedHome.Tint else Color.Transparent)
            .semantics {
                contentDescription = fullLabel
                stateDescription = if (expanded) "Expanded" else "Collapsed"
            }
            .clickable(role = Role.Button, onClickLabel = if (expanded) "Collapse $fullLabel" else "Expand $fullLabel", onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, contentDescription = null, tint = ConnectedHome.Blue, modifier = Modifier.size(18.dp))
        Text(label, color = if (expanded) ConnectedHome.Blue else ConnectedHome.Ink,
            fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f),
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (attention) Text("•", color = ConnectedHome.Blue, fontWeight = FontWeight.Bold)
        Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
            contentDescription = null, tint = ConnectedHome.Muted, modifier = Modifier.size(14.dp))
    }
}

internal fun nearbindDialogContext(context: android.content.Context): android.content.Context {
    ConnectedHome.load(context)
    return android.view.ContextThemeWrapper(context, if (ConnectedHome.isDark) R.style.NearbindDialogDark else R.style.NearbindDialogLight)
}

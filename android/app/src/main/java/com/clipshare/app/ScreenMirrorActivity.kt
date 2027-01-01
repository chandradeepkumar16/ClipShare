package com.clipshare.app

import androidx.compose.ui.graphics.toArgb
import android.app.Activity
import android.content.pm.ActivityInfo
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL

class ScreenMirrorActivity : Activity() {

    private var peerId: String = ""
    private var targetId: String = ""
    private var peerName: String = ""
    private var peerHost: String = ""
    private var peerPort: Int = 52520

    private var screenStreamJob: Job? = null
    private var screenImageView: ImageView? = null
    private var cursorOverlay: CursorOverlayView? = null

    private var udpSocket: DatagramSocket? = null
    private var peerAddress: InetAddress? = null

    // Trackpad gesture on right side
    private var lastTrackpadX = 0f
    private var lastTrackpadY = 0f
    private var trackpadDownTime = 0L
    private var trackpadMoved = false
    private var isDragging = false
    private val handler = Handler(Looper.getMainLooper())
    private var longPressRunnable: Runnable? = null
    private val LONG_PRESS_MS = 300L

    // Unified on-screen cursor position
    private var cursorX = 300f
    private var cursorY = 200f

    // Keyboard state
    private var shiftOn = false
    private var ctrlOn = false
    private var altOn = false
    private var capsOn = false
    private var shiftView: TextView? = null
    private var shiftView2: TextView? = null
    private var ctrlView: TextView? = null
    private var altView: TextView? = null
    private var capsView: TextView? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        ConnectedHome.load(this)
        super.onCreate(savedInstanceState)
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.setBackgroundDrawable(android.graphics.drawable.ColorDrawable(ConnectedHome.Canvas.toArgb()))
        if (android.os.Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        applyFullscreen()

        peerId = intent.getStringExtra("peerId") ?: ""
        targetId = intent.getStringExtra("targetId") ?: ""
        peerName = intent.getStringExtra("peerName") ?: "Desktop Mirror"
        peerHost = intent.getStringExtra("peerHost") ?: ""
        peerPort = intent.getIntExtra("peerPort", 52520)
        if (targetId.isEmpty()) initUdp()

        val mainContainer = FrameLayout(this)
        mainContainer.setBackgroundColor(ConnectedHome.Canvas.toArgb())

        val contentLayout = LinearLayout(this)
        contentLayout.orientation = LinearLayout.HORIZONTAL
        contentLayout.fitsSystemWindows = false
        contentLayout.setPadding(dp(8f), dp(32f), dp(44f), dp(8f))

        // ══════════════════════════════════════════════════════════════
        // ── LEFT SIDE (55%): LIVE LAPTOP SCREEN WITH ON-SCREEN CURSOR ──
        // ══════════════════════════════════════════════════════════════
        val leftFrame = FrameLayout(this)
        val leftBg = GradientDrawable().apply {
            setColor(0xFF000000.toInt())
            cornerRadius = dp(12f).toFloat()
            setStroke(dp(1f), 0x443B82F6.toInt())
        }
        leftFrame.background = leftBg

        val mirrorView = ImageView(this)
        mirrorView.scaleType = ImageView.ScaleType.FIT_XY
        mirrorView.setBackgroundColor(0xFF000000.toInt())
        mirrorView.setOnTouchListener { v, event -> handleScreenTouch(v, event) }
        leftFrame.addView(mirrorView, FrameLayout.LayoutParams(-1, -1))
        screenImageView = mirrorView

        // Cursor drawn directly over the mirrored laptop view
        val overlay = CursorOverlayView(this)
        leftFrame.addView(overlay, FrameLayout.LayoutParams(-1, -1))
        cursorOverlay = overlay

        contentLayout.addView(leftFrame, LinearLayout.LayoutParams(0, -1, 0.55f))

        // ══════════════════════════════════════════════════════════════
        // ── RIGHT SIDE (45%): DEDICATED TRACKPAD + BUTTONS + KEYBOARD ─
        // ══════════════════════════════════════════════════════════════
        val rightPanel = LinearLayout(this)
        rightPanel.orientation = LinearLayout.VERTICAL
        rightPanel.setPadding(dp(6f), 0, dp(2f), 0)

        // 1. MacBook Trackpad with drag indicator
        val trackpadBox = FrameLayout(this)
        val trackBg = GradientDrawable().apply {
            setColor(ConnectedHome.Surface.toArgb())
            cornerRadius = dp(10f).toFloat()
            setStroke(dp(1f), 0x33334155.toInt())
        }
        trackpadBox.background = trackBg
        val trackTouch = View(this)
        trackTouch.setOnTouchListener { _, event -> handleTrackpadTouch(event) }
        trackpadBox.addView(trackTouch, FrameLayout.LayoutParams(-1, -1))

        val trackLbl = TextView(this).apply {
            text = "⬚ Desktop Trackpad\n(Swipe to move • Tap click • Hold to drag)"
            setTextColor(ConnectedHome.Muted.toArgb())
            textSize = 10f
            gravity = Gravity.CENTER
        }
        trackpadBox.addView(trackLbl, FrameLayout.LayoutParams(-2, -2).apply { gravity = Gravity.CENTER })

        rightPanel.addView(trackpadBox, LinearLayout.LayoutParams(-1, 0, 1f).apply {
            bottomMargin = dp(4f)
        })

        // 2. Mouse buttons row
        val btnRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
        }
        val leftBtn = makeBtn("Left Click") { sendInput("click", "left") }
        val midBtn = makeBtn("Middle") { sendInput("click", "middle") }
        val rightBtn = makeBtn("Right Click") { sendInput("click", "right") }

        btnRow.addView(leftBtn, LinearLayout.LayoutParams(0, dp(34f), 1f).apply { setMargins(dp(2f), 0, dp(2f), 0) })
        btnRow.addView(midBtn, LinearLayout.LayoutParams(0, dp(34f), 0.7f).apply { setMargins(dp(2f), 0, dp(2f), 0) })
        btnRow.addView(rightBtn, LinearLayout.LayoutParams(0, dp(34f), 1f).apply { setMargins(dp(2f), 0, dp(2f), 0) })
        rightPanel.addView(btnRow, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(4f) })

        // 3. Full QWERTY Keyboard
        val kbPanel = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val rows = listOf(
            listOf("Esc","1","2","3","4","5","6","7","8","9","0","-","=","⌫"),
            listOf("Tab","q","w","e","r","t","y","u","i","o","p","[","]","\\"),
            listOf("Caps","a","s","d","f","g","h","j","k","l",";","'","Enter"),
            listOf("⇧","z","x","c","v","b","n","m",",",".","/","⇧"),
            listOf("Ctrl","Alt","Win","Space","←","↓","↑","→")
        )

        for (row in rows) {
            val rowLayout = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            for (key in row) {
                val weight = when (key) {
                    "Space" -> 3.5f
                    "⌫","Tab","Caps","Enter" -> 1.4f
                    "⇧" -> 1.6f
                    "Ctrl","Alt","Win" -> 1.2f
                    else -> 1f
                }
                val tv = makeKeyView(key)
                rowLayout.addView(tv, LinearLayout.LayoutParams(0, dp(32f), weight).apply {
                    setMargins(dp(1.2f), dp(1.2f), dp(1.2f), dp(1.2f))
                })
            }
            kbPanel.addView(rowLayout, LinearLayout.LayoutParams(-1, -2))
        }
        rightPanel.addView(kbPanel, LinearLayout.LayoutParams(-1, -2))

        contentLayout.addView(rightPanel, LinearLayout.LayoutParams(0, -1, 0.45f))
        mainContainer.addView(contentLayout, FrameLayout.LayoutParams(-1, -1))

        // ══════════════════════════════════════════════════════════════
        // ── TOP DYNAMIC ISLAND NOTCH (Below Android status bar)
        // ══════════════════════════════════════════════════════════════
        val notchLayout = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16f), dp(4f), dp(16f), dp(4f))
            background = GradientDrawable().apply {
                setColor(0xFFF3F5FC.toInt())
                cornerRadius = dp(16f).toFloat()
                setStroke(dp(1f), 0x333B82F6.toInt())
            }
        }

        val dot = View(this).apply {
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(0xFF22C55E.toInt()) }
        }
        notchLayout.addView(dot, LinearLayout.LayoutParams(dp(8f), dp(8f)).apply { setMargins(0, 0, dp(8f), 0) })

        val notchText = TextView(this).apply {
            text = "NearBind • ${peerName.ifBlank { "Live PC Mirror" }}"
            setTextColor(ConnectedHome.Ink.toArgb())
            textSize = 11f
            typeface = Typeface.DEFAULT_BOLD
        }
        notchLayout.addView(notchText, LinearLayout.LayoutParams(-2, -2))

        val notchLp = FrameLayout.LayoutParams(-2, -2).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            topMargin = dp(6f)
        }
        mainContainer.addView(notchLayout, notchLp)

        val sessionRoot = FrameLayout(this)
        sessionRoot.addView(mainContainer, FrameLayout.LayoutParams(-1, -1))
        sessionRoot.setBackgroundColor(ConnectedHome.Canvas.toArgb())
        sessionRoot.fitsSystemWindows = false
        val closeControl = makeBtn("×") { finish() }.apply {
            contentDescription = "Stop desktop viewing"; textSize = 22f
        }
        sessionRoot.addView(closeControl, FrameLayout.LayoutParams(dp(34f),dp(34f), Gravity.TOP or Gravity.RIGHT).apply {
            setMargins(0,dp(6f),dp(6f),0)
        })
        setContentView(sessionRoot)
        startScreenStream()
    }

    // Direct touch on the mirrored laptop display (moves cursor & clicks/drags smoothly)
    private fun handleScreenTouch(v: View, event: MotionEvent): Boolean {
        val w = v.width.toFloat()
        val h = v.height.toFloat()
        if (w <= 0f || h <= 0f) return true

        val touchX = event.x.coerceIn(0f, w)
        val touchY = event.y.coerceIn(0f, h)
        cursorX = touchX
        cursorY = touchY
        cursorOverlay?.updatePos(cursorX, cursorY)

        val normX = ((touchX / w) * 65535f).toInt()
        val normY = ((touchY / h) * 65535f).toInt()

        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                sendInputDirect("setpos_norm", normX, normY)
                sendInput("mdown", "left")
            }
            MotionEvent.ACTION_MOVE -> {
                sendInputDirect("setpos_norm", normX, normY)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                sendInputDirect("setpos_norm", normX, normY)
                sendInput("mup", "left")
            }
        }
        return true
    }

    // Touchpad on the separate right side (relative smooth gliding with drag mode)
    private fun handleTrackpadTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                trackpadDownTime = System.currentTimeMillis()
                lastTrackpadX = event.x
                lastTrackpadY = event.y
                trackpadMoved = false
                isDragging = false

                longPressRunnable = Runnable {
                    if (!trackpadMoved) {
                        isDragging = true
                        sendInput("mdown", "left")
                    }
                }
                handler.postDelayed(longPressRunnable!!, LONG_PRESS_MS)
            }
            MotionEvent.ACTION_MOVE -> {
                val dx = event.x - lastTrackpadX
                val dy = event.y - lastTrackpadY
                val dist = kotlin.math.hypot(dx, dy)
                if (dist > 1.2f) {
                    if (!isDragging) {
                        longPressRunnable?.let { handler.removeCallbacks(it) }
                    }
                    trackpadMoved = true

                    val w = screenImageView?.width?.toFloat() ?: 800f
                    val h = screenImageView?.height?.toFloat() ?: 500f
                    cursorX = (cursorX + dx * 1.5f).coerceIn(0f, w)
                    cursorY = (cursorY + dy * 1.5f).coerceIn(0f, h)
                    cursorOverlay?.updatePos(cursorX, cursorY)

                    // Synchronize to PC in normalized space
                    val normX = ((cursorX / w) * 65535f).toInt()
                    val normY = ((cursorY / h) * 65535f).toInt()
                    sendInputDirect("setpos_norm", normX, normY)
                }
                lastTrackpadX = event.x
                lastTrackpadY = event.y
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                longPressRunnable?.let { handler.removeCallbacks(it) }
                val dur = System.currentTimeMillis() - trackpadDownTime
                if (isDragging) {
                    sendInput("mup", "left")
                    isDragging = false
                } else if (!trackpadMoved && dur < 280) {
                    sendInput("click", "left")
                }
            }
        }
        return true
    }

    private fun signHttpHeaders(method: String, path: String): Map<String, String>? {
        return if (peerId.isNotEmpty() && PairingManager.isTrusted(peerId)) {
            PairingManager.sign(peerId, method, path)
        } else {
            PairingManager.signHost(peerHost, method, path)
        }
    }

    private fun startScreenStream() {
        screenStreamJob?.cancel()
        screenStreamJob = CoroutineScope(Dispatchers.IO).launch {
            while (isActive) {
                try {
                    val url = URL("http://${PairingManager.formatUrlHost(peerHost)}:$peerPort/api/screen-frame")
                    val conn = url.openConnection() as HttpURLConnection
                    signHttpHeaders("GET", "/api/screen-frame")?.forEach { (key, value) -> conn.setRequestProperty(key, value) }
                    if (targetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
                    conn.connectTimeout = 1500
                    conn.readTimeout = 1500
                    val responseStatus = conn.responseCode
                    if (responseStatus == 200) {
                        val bytes = conn.inputStream.use { it.readBytes() }
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        if (bmp != null) {
                            withContext(Dispatchers.Main) {
                                screenImageView?.setImageBitmap(bmp)
                            }
                        }
                    }
                    conn.disconnect()
                } catch (_: Exception) {}
                delay(16)
            }
        }
    }

    private fun stopScreenStream() {
        screenStreamJob?.cancel()
        screenStreamJob = null
    }

    private fun applyFullscreen() {
        androidx.core.view.WindowCompat.setDecorFitsSystemWindows(window, false)
        androidx.core.view.WindowInsetsControllerCompat(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
            systemBarsBehavior = androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(androidx.core.view.WindowInsetsCompat.Type.systemBars())
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) applyFullscreen()
    }

    private fun dp(v: Float): Int = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    private fun makeBtn(label: String, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label; gravity = Gravity.CENTER; textSize = 11f
            setTextColor(ConnectedHome.Ink.toArgb()); typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply { setColor(ConnectedHome.Surface.toArgb()); cornerRadius = dp(8f).toFloat() }
            setOnClickListener { onClick() }
            setOnTouchListener { v, e ->
                if (e.action == MotionEvent.ACTION_DOWN) (v.background as? GradientDrawable)?.setColor(ConnectedHome.Tint.toArgb())
                if (e.action == MotionEvent.ACTION_UP || e.action == MotionEvent.ACTION_CANCEL) (v.background as? GradientDrawable)?.setColor(ConnectedHome.Surface.toArgb())
                v.invalidate(); false
            }
        }
    }

    private fun makeKeyView(label: String): TextView {
        val tv = TextView(this).apply {
            text = if (label.length == 1 && label[0] in 'a'..'z') label.uppercase() else label
            gravity = Gravity.CENTER
            textSize = when (label) {
                "⌫","⇧","←","↓","↑","→" -> 14f
                "Space" -> 10f
                else -> 11f
            }
            setTextColor(ConnectedHome.Ink.toArgb())
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply { setColor(ConnectedHome.Surface.toArgb()); cornerRadius = dp(4f).toFloat() }
            isClickable = true; isFocusable = true
            setOnClickListener { onKeyPress(label) }
            setOnTouchListener { v, e ->
                when (e.action) {
                    MotionEvent.ACTION_DOWN -> (v.background as? GradientDrawable)?.setColor(ConnectedHome.Tint.toArgb())
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        val active = when (label) { "⇧" -> shiftOn; "Caps" -> capsOn; "Ctrl" -> ctrlOn; "Alt" -> altOn; else -> false }
                        (v.background as? GradientDrawable)?.setColor(if (active) ConnectedHome.Tint.toArgb() else ConnectedHome.Surface.toArgb())
                    }
                }
                v.invalidate(); false
            }
        }
        when (label) {
            "⇧" -> if (shiftView == null) shiftView = tv else shiftView2 = tv
            "Caps" -> capsView = tv
            "Ctrl" -> ctrlView = tv
            "Alt" -> altView = tv
        }
        return tv
    }

    private fun onKeyPress(label: String) {
        when (label) {
            "⇧" -> { shiftOn = !shiftOn; updateMod(shiftView, shiftOn); updateMod(shiftView2, shiftOn); return }
            "Caps" -> { capsOn = !capsOn; updateMod(capsView, capsOn); return }
            "Ctrl" -> { ctrlOn = !ctrlOn; updateMod(ctrlView, ctrlOn); return }
            "Alt" -> { altOn = !altOn; updateMod(altView, altOn); return }
        }
        val sk = when (label) {
            "Esc" -> "{ESC}"; "⌫" -> "{BACKSPACE}"; "Tab" -> "{TAB}"; "Enter" -> "{ENTER}"
            "Space" -> "{SPACE}"; "Win" -> "^{ESC}"; "←" -> "{LEFT}"; "→" -> "{RIGHT}"
            "↑" -> "{UP}"; "↓" -> "{DOWN}"
            "+" -> "{+}"; "^" -> "{^}"; "%" -> "{%}"; "~" -> "{~}"
            "(" -> "{(}"; ")" -> "{)}"; "{" -> "{{}"; "}" -> "{}}"
            else -> if (label.length == 1) {
                val c = label[0].lowercaseChar()
                if (c in 'a'..'z') {
                    val isUpper = (shiftOn xor capsOn)
                    if (isUpper) c.uppercaseChar().toString() else c.toString()
                } else label
            } else ""
        }
        if (sk.isEmpty()) return
        val sb = StringBuilder()
        if (ctrlOn) sb.append("^")
        if (altOn) sb.append("%")
        if (shiftOn && !(sk.length == 1 && sk[0] in 'A'..'Z')) sb.append("+")
        sb.append(sk)
        sendKeyCmd(sb.toString())
        if (shiftOn) { shiftOn = false; updateMod(shiftView, false); updateMod(shiftView2, false) }
        if (ctrlOn) { ctrlOn = false; updateMod(ctrlView, false) }
        if (altOn) { altOn = false; updateMod(altView, false) }
    }

    private fun updateMod(v: TextView?, on: Boolean) {
        v?.let { (it.background as? GradientDrawable)?.setColor(if (on) ConnectedHome.Tint.toArgb() else ConnectedHome.Surface.toArgb()); it.invalidate() }
    }

    private fun postHttpInput(jsonPayload: String) {
        if (peerHost.isEmpty()) return
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val url = URL("http://${PairingManager.formatUrlHost(peerHost)}:$peerPort/api/input")
                val conn = url.openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                signHttpHeaders("POST", "/api/input")?.forEach { (key, value) -> conn.setRequestProperty(key, value) }
                if (targetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
                conn.doOutput = true
                conn.connectTimeout = 500
                conn.readTimeout = 500
                conn.outputStream.use { it.write(jsonPayload.toByteArray(Charsets.UTF_8)) }
                val responseStatus = conn.responseCode
                if (responseStatus == 200) conn.inputStream.use { it.readBytes() }
                conn.disconnect()
            } catch (_: Exception) {}
        }
    }

    private fun sendKeyCmd(s: String) {
        val cmd = "key $s"
        val sock = udpSocket; val addr = peerAddress
        if (false && targetId.isEmpty() && sock != null && addr != null) {
            CoroutineScope(Dispatchers.IO).launch {
                try { val b = (PairingManager.signedUDP(peerHost, cmd) ?: return@launch).toByteArray(Charsets.UTF_8); sock.send(DatagramPacket(b, b.size, addr, peerPort)) } catch (_: Exception) {}
            }
            return
        }
        postHttpInput("""{"type":"key","key":${org.json.JSONObject.quote(s)}}""")
    }

    private fun sendInputDirect(type: String, x: Int, y: Int) {
        val cmd = "$type $x $y"
        val sock = udpSocket; val addr = peerAddress
        if (false && targetId.isEmpty() && sock != null && addr != null) {
            CoroutineScope(Dispatchers.IO).launch {
                try { val b = (PairingManager.signedUDP(peerHost, cmd) ?: return@launch).toByteArray(Charsets.UTF_8); sock.send(DatagramPacket(b, b.size, addr, peerPort)) } catch (_: Exception) {}
            }
            return
        }
        postHttpInput("""{"type":"$type","x":$x,"y":$y}""")
    }

    private fun sendInput(type: String, button: String = "left", dx: Int = 0, dy: Int = 0) {
        val cmd = when (type) { "move" -> "move $dx $dy"; "click" -> "click $button"; "mdown" -> "mdown $button"; "mup" -> "mup $button"; "scroll" -> "scroll ${dy * 120}"; else -> "" }
        if (cmd.isEmpty()) return
        val sock = udpSocket; val addr = peerAddress
        if (false && targetId.isEmpty() && sock != null && addr != null) {
            CoroutineScope(Dispatchers.IO).launch { try { val b = (PairingManager.signedUDP(peerHost, cmd) ?: return@launch).toByteArray(); sock.send(DatagramPacket(b, b.size, addr, peerPort)) } catch (_: Exception) {} }
            return
        }
        val json = when (type) {
            "move" -> """{"type":"move","dx":$dx,"dy":$dy}"""
            "click", "mdown", "mup" -> """{"type":"$type","button":"$button"}"""
            "scroll" -> """{"type":"scroll","dy":${dy * 120}}"""
            else -> ""
        }
        if (json.isNotEmpty()) postHttpInput(json)
    }

    override fun onResume() {
        super.onResume()
        if (targetId.isEmpty() && (udpSocket == null || udpSocket?.isClosed == true || peerAddress == null)) initUdp()
        startScreenStream()
    }

    private fun initUdp() { if (targetId.isNotEmpty()) return; CoroutineScope(Dispatchers.IO).launch { try { if (udpSocket == null || udpSocket?.isClosed == true) udpSocket = DatagramSocket(); if (peerHost.isNotEmpty() && peerAddress == null) peerAddress = InetAddress.getByName(peerHost) } catch (_: Exception) {} } }

    override fun onDestroy() {
        CoroutineScope(Dispatchers.IO).launch {
            runCatching {
                val c = URL("http://${PairingManager.formatUrlHost(peerHost)}:$peerPort/api/remote/session/stop").openConnection() as HttpURLConnection
                if (targetId.isNotEmpty()) c.setRequestProperty("X-ClipShare-Target-Id", targetId)
                c.requestMethod = "POST"; c.connectTimeout = 1500; c.readTimeout = 1500
                signHttpHeaders("POST", "/api/remote/session/stop")?.forEach { (k,v) -> c.setRequestProperty(k,v) }
                c.responseCode; c.disconnect()
            }
        }
        super.onDestroy()
        stopScreenStream()
        try { udpSocket?.close() } catch (_: Exception) {}
    }
}

class CursorOverlayView(context: Activity) : View(context) {
    private var posX = 200f
    private var posY = 200f
    private val paintFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.FILL
    }
    private val paintStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.BLACK
        style = Paint.Style.STROKE
        strokeWidth = 3f
    }
    private val cursorPath = Path().apply {
        moveTo(0f, 0f)
        lineTo(0f, 26f)
        lineTo(6f, 20f)
        lineTo(13f, 31f)
        lineTo(17f, 28f)
        lineTo(10f, 17f)
        lineTo(18f, 17f)
        close()
    }

    fun updatePos(x: Float, y: Float) {
        posX = x
        posY = y
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        canvas.save()
        canvas.translate(posX, posY)
        canvas.drawPath(cursorPath, paintFill)
        canvas.drawPath(cursorPath, paintStroke)
        canvas.restore()
    }
}

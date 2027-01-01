package com.clipshare.app

import androidx.compose.ui.graphics.toArgb
import android.app.Activity
import android.content.pm.ActivityInfo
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
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.asCoroutineDispatcher
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL

class TouchpadActivity : Activity() {

    private val approvalScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val inputDispatcher = java.util.concurrent.Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val inputScope = CoroutineScope(SupervisorJob() + inputDispatcher)
    @Volatile private var remoteReady = false
    private var lastNoticeAt = 0L
    private var maxPointerCount = 0
    private var peerId: String = ""
    private var targetId: String = ""
    private var peerHost: String = ""
    private var peerPort: Int = 52520

    private var lastX = 0f
    private var lastY = 0f
    private var downTime = 0L
    private var downX = 0f
    private var downY = 0f
    private var moved = false
    private var dragging = false
    private var pointerCount = 0

    private val handler = Handler(Looper.getMainLooper())
    private var pendingDx = 0f
    private var pendingDy = 0f
    private var flushScheduled = false
    private val FLUSH_MS = 10L
    private val flushRunnable = Runnable { flushMove() }

    private var udpSocket: DatagramSocket? = null
    private var peerAddress: InetAddress? = null

    private val LONG_PRESS_MS = 400L
    private var longPressRunnable: Runnable? = null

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
        peerHost = intent.getStringExtra("peerHost") ?: ""
        peerPort = intent.getIntExtra("peerPort", 52520)
        if (targetId.isEmpty()) initUdp()

        val root = LinearLayout(this)
        root.orientation = LinearLayout.HORIZONTAL
        root.setBackgroundColor(ConnectedHome.Canvas.toArgb())
        root.fitsSystemWindows = false
        root.setPadding(dp(12f), dp(6f), dp(48f), dp(6f))

        // ── LEFT: Trackpad + mouse buttons (38% width) ──
        val leftPanel = LinearLayout(this)
        leftPanel.orientation = LinearLayout.VERTICAL

        val trackpad = FrameLayout(this)
        val trackBg = GradientDrawable().apply { setColor(ConnectedHome.Surface.toArgb()); cornerRadius = dp(12f).toFloat() }
        trackpad.background = trackBg
        val touchView = View(this)
        touchView.setOnTouchListener { _, event -> handleTouch(event) }
        trackpad.addView(touchView, FrameLayout.LayoutParams(-1, -1))
        val lbl = TextView(this).apply {
            text = "⬚ Desktop Trackpad"; setTextColor(ConnectedHome.Muted.toArgb()); textSize = 13f; gravity = Gravity.CENTER
        }
        trackpad.addView(lbl, FrameLayout.LayoutParams(-2, -2).apply { gravity = Gravity.CENTER })

        leftPanel.addView(trackpad, LinearLayout.LayoutParams(-1, 0, 1f).apply {
            setMargins(dp(4f), dp(4f), dp(4f), dp(4f))
        })

        // Mouse buttons row
        val btnRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
        for (b in listOf("Left Click" to "left", "Middle" to "middle", "Right Click" to "right")) {
            val btn = makeBtn(b.first) { sendInput("click", b.second) }
            btnRow.addView(btn, LinearLayout.LayoutParams(0, dp(38f), 1f).apply { setMargins(dp(3f), 0, dp(3f), 0) })
        }
        leftPanel.addView(btnRow, LinearLayout.LayoutParams(-1, -2).apply {
            setMargins(dp(4f), dp(2f), dp(4f), dp(4f))
        })

        root.addView(leftPanel, LinearLayout.LayoutParams(0, -1, 0.38f))

        // ── RIGHT: Full keyboard (62% width with larger keys) ──
        val kbPanel = LinearLayout(this)
        kbPanel.orientation = LinearLayout.VERTICAL
        kbPanel.gravity = Gravity.CENTER_VERTICAL
        kbPanel.setPadding(dp(4f), dp(2f), dp(4f), dp(2f))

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
                rowLayout.addView(tv, LinearLayout.LayoutParams(0, dp(44f), weight).apply {
                    setMargins(dp(2f), dp(2f), dp(2f), dp(2f))
                })
            }
            kbPanel.addView(rowLayout, LinearLayout.LayoutParams(-1, -2))
        }

        root.addView(kbPanel, LinearLayout.LayoutParams(0, -1, 0.62f))
        val sessionRoot = FrameLayout(this)
        sessionRoot.addView(root, FrameLayout.LayoutParams(-1, -1))
        sessionRoot.setBackgroundColor(ConnectedHome.Canvas.toArgb())
        sessionRoot.fitsSystemWindows = false
        val stopControl = makeBtn("×") { finish() }.apply { contentDescription = "Stop remote control"; textSize = 22f }
        sessionRoot.addView(stopControl, FrameLayout.LayoutParams(dp(34f),dp(34f), Gravity.TOP or Gravity.RIGHT).apply {
            setMargins(0,dp(6f),dp(6f),0)
        })
        setContentView(sessionRoot)
        requestApproval()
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

    private fun notice(message: String) {
        val now = System.currentTimeMillis()
        if (now - lastNoticeAt < 5000) return
        lastNoticeAt = now
        runOnUiThread { android.widget.Toast.makeText(this, message, android.widget.Toast.LENGTH_SHORT).show() }
    }

    private fun requestApproval() {
        approvalScope.launch {
            while (isActive) {
                var connection: HttpURLConnection? = null
                try {
                    connection = URL("http://${PairingManager.formatUrlHost(peerHost)}:$peerPort/api/screen-info").openConnection() as HttpURLConnection
                    connection.connectTimeout = 1500; connection.readTimeout = 1500
                    signHttpHeaders("GET", "/api/screen-info")?.forEach { (k,v) -> connection.setRequestProperty(k,v) }
                    if (targetId.isNotEmpty()) connection.setRequestProperty("X-ClipShare-Target-Id", targetId)
                    remoteReady = connection.responseCode == 200
                    if (!remoteReady) notice("Approve remote control in Nearbind on Windows")
                } catch (_: Exception) {
                    remoteReady = false
                    notice("Cannot reach Windows. Check Nearbind and the Wi-Fi connection")
                } finally { connection?.disconnect() }
                delay(2000)
            }
        }
    }

    private fun dp(v: Float): Int = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    private fun makeBtn(label: String, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label; gravity = Gravity.CENTER; textSize = 11f; isSingleLine = true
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
                "⌫","⇧","←","↓","↑","→" -> 16f
                "Space" -> 12f
                else -> 14f
            }
            setTextColor(ConnectedHome.Ink.toArgb())
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply { setColor(ConnectedHome.Surface.toArgb()); cornerRadius = dp(5f).toFloat() }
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

    private fun signHttpHeaders(method: String, path: String): Map<String, String>? {
        return if (peerId.isNotEmpty() && PairingManager.isTrusted(peerId)) {
            PairingManager.sign(peerId, method, path)
        } else {
            PairingManager.signHost(peerHost, method, path)
        }
    }

    private fun postHttpInput(jsonPayload: String) {
        if (peerHost.isEmpty()) return
        inputScope.launch {
            if (!remoteReady) return@launch
            try {
                val url = URL("http://${PairingManager.formatUrlHost(peerHost)}:$peerPort/api/input")
                val conn = url.openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                signHttpHeaders("POST", "/api/input")?.forEach { (key, value) -> conn.setRequestProperty(key, value) }
                if (targetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
                conn.doOutput = true
                conn.connectTimeout = 1500
                conn.readTimeout = 1500
                conn.outputStream.use { it.write(jsonPayload.toByteArray(Charsets.UTF_8)) }
                val responseStatus = conn.responseCode
                if (responseStatus == 200) conn.inputStream.use { it.readBytes() }
                else { remoteReady = false; notice("Remote control stopped. Check approval on Windows") }
                conn.disconnect()
            } catch (_: Exception) { remoteReady = false; notice("Input could not reach Windows") }
        }
    }

    private fun dispatchRemoteInput(command: String, json: String) {
        if (!remoteReady) return
        val socket = udpSocket; val address = peerAddress
        if (targetId.isEmpty() && socket != null && address != null) {
            inputScope.launch {
                if (!remoteReady) return@launch
                try {
                    val h = signHttpHeaders("UDP", command) ?: error("Device trust unavailable")
                    val packet = "CS1|${h["X-ClipShare-Id"]}|${h["X-ClipShare-Time"]}|${h["X-ClipShare-Nonce"]}|$command:${h["X-ClipShare-Signature"]}"
                    val bytes = packet.toByteArray(Charsets.UTF_8)
                    socket.send(DatagramPacket(bytes, bytes.size, address, peerPort))
                } catch (_: Exception) { peerAddress = null; postHttpInput(json) }
            }
        } else postHttpInput(json)
    }

    private fun sendKeyCmd(s: String) {
        dispatchRemoteInput("key $s", """{"type":"key","key":${org.json.JSONObject.quote(s)}}""")
    }

    private fun handleTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pointerCount = 1; maxPointerCount = 1; downTime = System.currentTimeMillis()
                downX = event.x; downY = event.y; lastX = event.x; lastY = event.y
                moved = false; dragging = false
                longPressRunnable = Runnable { if (!moved) { dragging = true; sendInput("mdown", "left") } }
                handler.postDelayed(longPressRunnable!!, LONG_PRESS_MS)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                pointerCount = event.pointerCount
                maxPointerCount = maxOf(maxPointerCount, pointerCount)
                if (pointerCount == 2) { lastY = (event.getY(0) + event.getY(1)) / 2f; longPressRunnable?.let { handler.removeCallbacks(it) } }
            }
            MotionEvent.ACTION_MOVE -> {
                if (pointerCount <= 1) {
                    val dx = event.x - lastX; val dy = event.y - lastY
                    val dist = kotlin.math.hypot(dx, dy)
                    if (dist > 0.5f) { moved = true; longPressRunnable?.let { handler.removeCallbacks(it) } }
                    val a = when { dist > 40f -> 2.6f; dist > 20f -> 2.0f; dist > 8f -> 1.5f; else -> 1.1f }
                    pendingDx += dx * a; pendingDy += dy * a; scheduleFlush()
                    lastX = event.x; lastY = event.y
                } else if (pointerCount >= 2) {
                    val cy = (event.getY(0) + event.getY(1)) / 2f; val dy = cy - lastY
                    if (kotlin.math.abs(dy) > 2) { moved = true; longPressRunnable?.let { handler.removeCallbacks(it) }; sendInput("scroll", dy = if (dy > 0) -1 else 1) }
                    lastY = cy
                }
            }
            MotionEvent.ACTION_POINTER_UP -> pointerCount = event.pointerCount - 1
            MotionEvent.ACTION_UP -> {
                longPressRunnable?.let { handler.removeCallbacks(it) }; flushMove()
                val dur = System.currentTimeMillis() - downTime
                if (dragging) { sendInput("mup", "left"); dragging = false }
                else if (!moved && dur < 300) { when { maxPointerCount <= 1 -> sendInput("click", "left"); maxPointerCount == 2 -> sendInput("click", "right"); else -> sendInput("click", "middle") } }
                pointerCount = 0; moved = false
            }
            MotionEvent.ACTION_CANCEL -> { longPressRunnable?.let { handler.removeCallbacks(it) }; flushMove(); if (dragging) { sendInput("mup", "left"); dragging = false } }
        }
        return true
    }

    private fun scheduleFlush() { if (!flushScheduled) { flushScheduled = true; handler.postDelayed(flushRunnable, FLUSH_MS) } }
    private fun flushMove() {
        if (kotlin.math.abs(pendingDx) >= 1f || kotlin.math.abs(pendingDy) >= 1f) {
            val sx = pendingDx.toInt(); val sy = pendingDy.toInt(); pendingDx -= sx; pendingDy -= sy; sendInput("move", dx = sx, dy = sy)
        }; flushScheduled = false
    }

    private fun sendInput(type: String, button: String = "left", dx: Int = 0, dy: Int = 0) {
        val command = when (type) {
            "move" -> "move $dx $dy"
            "click", "mdown", "mup" -> "$type $button"
            "scroll" -> "scroll ${dy * 120}"
            else -> return
        }
        val json = when (type) {
            "move" -> """{"type":"move","dx":$dx,"dy":$dy}"""
            "click", "mdown", "mup" -> """{"type":"$type","button":"$button"}"""
            else -> """{"type":"scroll","dy":${dy * 120}}"""
        }
        dispatchRemoteInput(command, json)
    }

    override fun onResume() { super.onResume(); if (targetId.isEmpty() && (udpSocket == null || udpSocket?.isClosed == true || peerAddress == null)) initUdp() }
    private fun initUdp() { if (targetId.isNotEmpty()) return; CoroutineScope(Dispatchers.IO).launch { try { if (udpSocket == null || udpSocket?.isClosed == true) udpSocket = DatagramSocket(); if (peerHost.isNotEmpty() && peerAddress == null) peerAddress = InetAddress.getByName(peerHost) } catch (_: Exception) {} } }
    override fun onDestroy() {
        remoteReady = false
        approvalScope.cancel()
        inputScope.cancel()
        inputDispatcher.close()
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
        handler.removeCallbacksAndMessages(null)
        try { udpSocket?.close() } catch (_: Exception) {}
    }
}

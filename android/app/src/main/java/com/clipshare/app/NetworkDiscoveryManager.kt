package com.clipshare.app

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.util.Log
import androidx.lifecycle.LiveData
import androidx.lifecycle.MutableLiveData
import kotlinx.coroutines.*
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class NetworkDiscoveryManager(private val context: Context, private val localPort: Int) {

    private val TAG = "ClipShare_Discovery"
    private val PREFS = "clipshare_prefs"

    val deviceId: String
    val deviceName: String = "${Build.MANUFACTURER} ${Build.MODEL}".trim()

    init {
        val sp = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        var id = sp.getString("device_id", null)
        if (id == null) {
            id = UUID.randomUUID().toString()
            sp.edit().putString("device_id", id).apply()
        }
        deviceId = id
    }

    private val wifiManager = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private var multicastLock: WifiManager.MulticastLock? = null

    private val _peersMap = ConcurrentHashMap<String, DevicePeer>()
    private val _failCounts = ConcurrentHashMap<String, Int>()
    private val _peersList = MutableLiveData<List<DevicePeer>>(emptyList())
    val peersList: LiveData<List<DevicePeer>> = _peersList

    private var isScanning = true

    fun start() {
        acquireMulticastLock()
        startPeriodicSweep()
    }

    fun stop() {
        isScanning = false
        multicastLock?.release()
    }

    private fun acquireMulticastLock() {
        try {
            multicastLock = wifiManager.createMulticastLock("clipShareMulticastLock").apply {
                setReferenceCounted(true)
                acquire()
            }
        } catch (e: Exception) {}
    }

    private fun getSubnetPrefix(): String? {
        try {
            // First try wifi connectionInfo ip
            val wifiIp = wifiManager.connectionInfo.ipAddress
            if (wifiIp != 0) {
                return "${wifiIp and 0xFF}.${(wifiIp shr 8) and 0xFF}.${(wifiIp shr 16) and 0xFF}"
            }
            // Fallback to active NetworkInterface (including mobile hotspot ap0, rndis0, wlan0)
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val intf = interfaces.nextElement()
                if (intf.isLoopback || !intf.isUp) continue
                for (addr in intf.inetAddresses) {
                    if (!addr.isLoopbackAddress && addr is Inet4Address) {
                        val host = addr.hostAddress ?: continue
                        if (!host.startsWith("127.")) {
                            val parts = host.split(".")
                            if (parts.size == 4) {
                                return "${parts[0]}.${parts[1]}.${parts[2]}"
                            }
                        }
                    }
                }
            }
        } catch (e: Exception) {}
        return null
    }

    private fun startPeriodicSweep() {
        CoroutineScope(Dispatchers.IO).launch {
            while (isScanning) {
                val prefix = getSubnetPrefix() ?: "192.168.1"
                
                // Concurrent burst scanning with max 32 parallel coroutines (takes only ~1.5s for 254 IPs)
                val dispatcher = Dispatchers.IO.limitedParallelism(32)
                val jobs = (1..254).map { i ->
                    launch(dispatcher) {
                        probeDevice("$prefix.$i")
                    }
                }
                jobs.joinAll()
                delay(4000)
            }
        }
    }

    fun addManualPeer(ip: String, port: Int = 52520) {
        CoroutineScope(Dispatchers.IO).launch {
            probeDevice(ip, port)
        }
    }

    private fun probeDevice(ip: String, port: Int = 52520) {
        try {
            val url = URL("http://$ip:$port/api/ping")
            val conn = url.openConnection() as HttpURLConnection
            conn.connectTimeout = 800
            conn.readTimeout = 800
            if (conn.responseCode == 200) {
                val body = conn.inputStream.bufferedReader().readText()
                val json = JSONObject(body)
                val id = json.optString("id", ip)
                if (id == deviceId) return // Ignore self

                val name = json.optString("name", "Device ($ip)")
                val os = json.optString("os", "unknown")

                val peer = DevicePeer(
                    id = id,
                    name = name,
                    os = os,
                    host = ip,
                    port = port
                )
                _failCounts[ip] = 0
                _peersMap[ip] = peer
                _peersList.postValue(_peersMap.values.toList())
            } else {
                handleProbeFailure(ip)
            }
        } catch (e: Exception) {
            handleProbeFailure(ip)
        }
    }

    private fun handleProbeFailure(ip: String) {
        if (_peersMap.containsKey(ip)) {
            val count = (_failCounts[ip] ?: 0) + 1
            _failCounts[ip] = count
            // Only prune after 3 consecutive failed sweeps to prevent momentary drops
            if (count >= 3) {
                _peersMap.remove(ip)
                _failCounts.remove(ip)
                _peersList.postValue(_peersMap.values.toList())
            }
        }
    }
}

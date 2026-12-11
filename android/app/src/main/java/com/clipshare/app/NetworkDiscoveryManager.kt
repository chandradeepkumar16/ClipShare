package com.clipshare.app

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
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
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.atomic.AtomicBoolean

class NetworkDiscoveryManager(private val context: Context, private val localPort: Int) {

    private val TAG = "ClipShare_Discovery"
    private val PREFS = "clipshare_prefs"
    private val SERVICE_TYPE = "_clipshare._tcp."
    private val candidatePorts = listOf(52520, 52521, 52522)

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
    private val nsdManager = context.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var multicastLock: WifiManager.MulticastLock? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null

    private val _peersMap = ConcurrentHashMap<String, DevicePeer>()
    private val peerLock = Any()
    private val _failCounts = ConcurrentHashMap<String, Int>()
    private val _manualEndpoints = CopyOnWriteArraySet<String>()
    private val _peersList = MutableLiveData<List<DevicePeer>>(emptyList())
    val peersList: LiveData<List<DevicePeer>> = _peersList

    private val resolveQueue = ConcurrentLinkedQueue<NsdServiceInfo>()
    private val isResolving = AtomicBoolean(false)
    private val sweepScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var sweepJob: Job? = null
    private var trustedProbeJob: Job? = null
    private var wifiRefreshJob: Job? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    var onNetworkStatusChanged: (() -> Unit)? = null

    @Volatile
    private var isScanning = false

    fun start() {
        if (isScanning) return
        isScanning = true
        acquireMulticastLock()
        registerNsdService()
        startNsdDiscovery()
        startPeriodicSweep()
        trustedProbeJob = sweepScope.launch {
            while (isScanning) {
                PairingManager.state.value.peers.forEach { peer ->
                    if (peer.host.isNotBlank() && peer.port > 0) probeDevice(peer.host, peer.port)
                }
                delay(5000)
            }
        }
        val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                onNetworkStatusChanged?.invoke()
                refreshWifiDiscovery()
            }
            override fun onLost(network: Network) {
                onNetworkStatusChanged?.invoke()
                refreshWifiDiscovery()
            }
        }
        try {
            connectivity.registerNetworkCallback(NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), callback)
            networkCallback = callback
        } catch (e: Exception) { Log.w(TAG, "Wi-Fi callback unavailable: ${e.message}") }
    }

    fun stop() {
        isScanning = false
        sweepJob?.cancel()
        trustedProbeJob?.cancel()
        wifiRefreshJob?.cancel()
        sweepJob = null
        trustedProbeJob = null
        networkCallback?.let {
            try { (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
                .unregisterNetworkCallback(it) } catch (_: Exception) {}
        }
        networkCallback = null
        stopNsd()
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun refreshWifiDiscovery() {
        wifiRefreshJob?.cancel()
        wifiRefreshJob = sweepScope.launch {
            delay(1000)
            if (!isScanning) return@launch
            stopNsd()
            acquireMulticastLock()
            registerNsdService()
            startNsdDiscovery()
            PairingManager.state.value.peers.forEach { peer ->
                if (peer.host.isNotBlank() && peer.port > 0) probeDevice(peer.host, peer.port)
            }
        }
    }

    private fun acquireMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) return
            multicastLock = wifiManager.createMulticastLock("clipShareMulticastLock").apply {
                setReferenceCounted(false)
                acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "MulticastLock error: ${e.message}")
        }
    }

    private fun registerNsdService() {
        try {
            val serviceInfo = NsdServiceInfo().apply {
                serviceName = deviceName
                serviceType = SERVICE_TYPE
                port = localPort
                setAttribute("id", deviceId)
                setAttribute("name", deviceName)
                setAttribute("os", "android")
                setAttribute("port", localPort.toString())
                setAttribute("v", "1")
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(info: NsdServiceInfo) {
                    Log.d(TAG, "NSD service registered: ${info.serviceName}")
                }
                override fun onRegistrationFailed(info: NsdServiceInfo, errorCode: Int) {
                    Log.w(TAG, "NSD registration failed: $errorCode")
                }
                override fun onServiceUnregistered(info: NsdServiceInfo) {}
                override fun onUnregistrationFailed(info: NsdServiceInfo, errorCode: Int) {}
            }
            nsdManager.registerService(serviceInfo, NsdManager.PROTOCOL_DNS_SD, listener)
            registrationListener = listener
        } catch (e: Exception) {
            Log.w(TAG, "NSD registerService error: ${e.message}")
        }
    }

    private fun startNsdDiscovery() {
        try {
            val listener = object : NsdManager.DiscoveryListener {
                override fun onDiscoveryStarted(regType: String) {
                    Log.d(TAG, "NSD discovery started for $regType")
                }
                override fun onServiceFound(service: NsdServiceInfo) {
                    if (service.serviceType.contains("_clipshare._tcp")) {
                        resolveQueue.add(service)
                        drainResolveQueue()
                    }
                }
                override fun onServiceLost(service: NsdServiceInfo) {
                    Log.d(TAG, "NSD service lost: ${service.serviceName}")
                }
                override fun onDiscoveryStopped(serviceType: String) {}
                override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                    Log.w(TAG, "NSD startDiscoveryFailed: $errorCode")
                }
                override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            }
            nsdManager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
            discoveryListener = listener
        } catch (e: Exception) {
            Log.w(TAG, "NSD discoverServices error: ${e.message}")
        }
    }

    private fun drainResolveQueue() {
        if (!isResolving.compareAndSet(false, true)) return
        val next = resolveQueue.poll()
        if (next == null) {
            isResolving.set(false)
            return
        }
        try {
            @Suppress("DEPRECATION")
            nsdManager.resolveService(next, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    Log.w(TAG, "NSD resolve failed ($errorCode) for ${serviceInfo.serviceName}")
                    isResolving.set(false)
                    drainResolveQueue()
                }
                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    val hostObj = serviceInfo.host
                    val hostAddr = hostObj?.hostAddress
                    val port = if (serviceInfo.port > 0) serviceInfo.port else 52520
                    if (hostObj is Inet4Address && !hostAddr.isNullOrBlank()) {
                        val cleanIp = hostAddr.substringBefore('%')
                        Log.d(TAG, "NSD resolved ${serviceInfo.serviceName} -> $cleanIp:$port")
                        CoroutineScope(Dispatchers.IO).launch {
                            probeDevice(cleanIp, port)
                        }
                    } else if (!hostAddr.isNullOrBlank()) {
                        Log.d(TAG, "Skipping non-IPv4 NSD host for ${serviceInfo.serviceName}: $hostAddr")
                    }
                    isResolving.set(false)
                    drainResolveQueue()
                }
            })
        } catch (e: Exception) {
            isResolving.set(false)
        }
    }

    private fun stopNsd() {
        try {
            registrationListener?.let { nsdManager.unregisterService(it) }
        } catch (_: Exception) {}
        try {
            discoveryListener?.let { nsdManager.stopServiceDiscovery(it) }
        } catch (_: Exception) {}
        registrationListener = null
        discoveryListener = null
    }

    private fun getSubnetPrefix(): String? {
        try {
            @Suppress("DEPRECATION")
            val wifiIp = wifiManager.connectionInfo.ipAddress
            if (wifiIp != 0) {
                return "${wifiIp and 0xFF}.${(wifiIp shr 8) and 0xFF}.${(wifiIp shr 16) and 0xFF}"
            }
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

    @OptIn(ExperimentalCoroutinesApi::class)
    private fun startPeriodicSweep() {
        sweepJob = sweepScope.launch {
            while (isScanning) {
                val prefix = getSubnetPrefix()
                val dispatcher = Dispatchers.IO.limitedParallelism(48)

                for (entry in _manualEndpoints) {
                    launch(dispatcher) {
                        val parts = entry.split(":")
                        val ip = parts[0]
                        val port = parts.getOrNull(1)?.toIntOrNull()
                        if (port != null) {
                            probeDevice(ip, port)
                        } else {
                            candidatePorts.forEach { p -> probeDevice(ip, p) }
                        }
                    }
                }

                // Bonjour resolves non-default ports. The fallback probes one port.
                if (prefix != null) {
                    val jobs = (1..254).map { i ->
                        launch(dispatcher) { probeDevice("$prefix.$i", 52520) }
                    }
                    jobs.joinAll()
                }
                delay(120000)
            }
        }
    }

    fun addManualPeer(ip: String, port: Int = 52520) {
        val trimmed = ip.trim()
        if (trimmed.isEmpty()) return
        _manualEndpoints.add(trimmed)
        val colonIdx = trimmed.lastIndexOf(':')
        val parsedPort = if (colonIdx > 0 && !trimmed.contains(']')) {
            trimmed.substring(colonIdx + 1).toIntOrNull()
        } else null
        val targetHost = if (parsedPort != null) trimmed.substring(0, colonIdx) else trimmed

        CoroutineScope(Dispatchers.IO).launch {
            if (parsedPort != null) {
                probeDevice(targetHost, parsedPort)
            } else {
                candidatePorts.forEach { p -> probeDevice(targetHost, p) }
            }
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    fun rescan() {
        if (!isScanning) {
            start()
            return
        }
        refreshWifiDiscovery()
        sweepScope.launch {
            sweepJob?.cancelAndJoin()
            val dispatcher = Dispatchers.IO.limitedParallelism(48)
            val probes = mutableListOf<Job>()
            for (entry in _manualEndpoints) {
                probes += launch(dispatcher) {
                    val parts = entry.split(":")
                    val port = parts.getOrNull(1)?.toIntOrNull()
                    if (port != null) probeDevice(parts[0], port)
                    else candidatePorts.forEach { candidate -> probeDevice(parts[0], candidate) }
                }
            }
            getSubnetPrefix()?.let { prefix ->
                probes += (1..254).map { host -> launch(dispatcher) { probeDevice("$prefix.$host", 52520) } }
            }
            probes.joinAll()
            if (isScanning) startPeriodicSweep()
        }
    }

    private fun publishSortedPeers() {
        val sorted = _peersMap.values.sortedWith(compareBy<DevicePeer> { it.name.lowercase() }.thenBy { it.port })
        _peersList.postValue(sorted)
    }

    private fun probeDevice(ip: String, port: Int = 52520) {
        var conn: HttpURLConnection? = null
        try {
            val urlHost = if (ip.contains(":") && !ip.startsWith("[")) "[$ip]" else ip
            val url = URL("http://$urlHost:$port/api/ping")
            conn = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 750
                readTimeout = 750
            }
            if (conn.responseCode == 200) {
                val body = conn.inputStream.bufferedReader().readText()
                val json = JSONObject(body)
                val id = json.optString("id", "$ip:$port")
                if (id == deviceId) return // Ignore self

                val name = json.optString("name", "Device ($ip)")
                val os = json.optString("os", "unknown")
                val peerPort = json.optInt("port", port)

                val peer = DevicePeer(
                    id = id,
                    name = name,
                    os = os,
                    host = urlHost,
                    port = peerPort
                )
                val existing = _peersMap[id]
                if (existing != null && !existing.host.startsWith("127.") && ip.startsWith("127.") && existing.port == peerPort) {
                    return
                }
                _failCounts["$ip:$peerPort"] = 0
                _failCounts["$ip:$port"] = 0
                synchronized(peerLock) {
                    // A peer may return a new UUID after reinstalling. The
                    // current ping is authoritative for this address and port.
                    for ((oldId, oldPeer) in _peersMap) {
                        if (oldId != id && oldPeer.host == urlHost && oldPeer.port == peerPort) {
                            _peersMap.remove(oldId, oldPeer)
                        }
                    }
                    _peersMap[id] = peer
                    publishSortedPeers()
                }
            } else {
                handleProbeFailure(ip, port)
            }
        } catch (e: Exception) {
            handleProbeFailure(ip, port)
        } finally {
            conn?.disconnect()
        }
    }

    private fun handleProbeFailure(ip: String, port: Int) {
        val urlHost = if (ip.contains(":") && !ip.startsWith("[")) "[$ip]" else ip
        val matching = _peersMap.values.filter { (it.host == ip || it.host == urlHost) && it.port == port }
        if (matching.isEmpty()) return

        val endpointKey = "$ip:$port"
        val count = (_failCounts[endpointKey] ?: 0) + 1
        _failCounts[endpointKey] = count
        if (count >= 3) {
            synchronized(peerLock) {
                matching.forEach { _peersMap.remove(it.id, it) }
                _failCounts.remove(endpointKey)
                publishSortedPeers()
            }
        }
    }
}

package com.example.wifi_camera_controller

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import android.util.Log
import com.example.wifi_camera_controller.BuildConfig
import io.flutter.embedding.android.FlutterActivity
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.atomic.AtomicBoolean

/// Join the Camera-X1 AP and wait for a 192.168.42.x client address.
object CameraWifiHelper {
    private const val TAG = "CameraWifiHelper"

    private fun logI(message: String) {
        if (BuildConfig.DEBUG) Log.i(TAG, message)
    }

    private fun logW(message: String) {
        if (BuildConfig.DEBUG) Log.w(TAG, message)
    }

    const val CAMERA_SUBNET_PREFIX = "192.168.42."
    const val CAMERA_COMMAND_HOST = "192.168.42.1"
    const val CAMERA_COMMAND_PORT = 7878

    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeCallback: ConnectivityManager.NetworkCallback? = null
    private var activeTimeout: Runnable? = null
    private var persistentNetworkCallback: ConnectivityManager.NetworkCallback? = null
    private var cameraNetwork: Network? = null
    private var expectedCameraSsid: String? = null
    private val joinInFlight = AtomicBoolean(false)

    private fun alreadyOnCameraAp(context: Context, ssid: String): Boolean {
        expectedCameraSsid = ssid.trim()
        if (clientIpOnCameraSubnet(context) == null) return false
        val currentSsid = readConnectedSsid(context)
        return currentSsid == null || ssidMatches(context, ssid)
    }

    fun isOnCameraSubnet(context: Context): Boolean {
        return clientIpOnCameraSubnet(context) != null
    }

    fun clearJoinState() {
        expectedCameraSsid = null
    }

    fun connectedSsid(context: Context): String? = readConnectedSsid(context)

    fun clientIpOnCameraSubnet(context: Context): String? {
        val currentSsid = readConnectedSsid(context)
        if (expectedCameraSsid != null &&
            currentSsid != null &&
            !currentSsid.equals(expectedCameraSsid!!.trim(), ignoreCase = true)
        ) {
            return null
        }

        // Huawei / Android 10: WifiManager updates before LinkProperties.
        clientIpFromWifiManager(context, requireSsidMatch = false)?.let { return it }

        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return null

        val active = cm.activeNetwork
        if (active != null) {
            clientIpOnNetwork(cm, active)?.let { return it }
        }

        for (network in cm.allNetworks) {
            clientIpOnNetwork(cm, network)?.let { return it }
        }

        return null
    }

    @Suppress("DEPRECATION")
    private fun clientIpFromWifiManager(
        context: Context,
        requireSsidMatch: Boolean = true,
    ): String? {
        if (requireSsidMatch &&
            expectedCameraSsid != null &&
            readConnectedSsid(context) != null &&
            !ssidMatches(context, expectedCameraSsid!!)
        ) {
            return null
        }
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE)
            as? WifiManager ?: return null
        val info = wifi.connectionInfo ?: return null
        val ipInt = info.ipAddress
        if (ipInt == 0) return null
        val ip = listOf(
            ipInt and 0xff,
            ipInt shr 8 and 0xff,
            ipInt shr 16 and 0xff,
            ipInt shr 24 and 0xff,
        ).joinToString(".")
        return if (ip.startsWith(CAMERA_SUBNET_PREFIX) && ip != CAMERA_COMMAND_HOST) ip else null
    }

    private fun clientIpOnNetwork(cm: ConnectivityManager, network: Network): String? {
        val caps = cm.getNetworkCapabilities(network) ?: return null
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return null
        val props = cm.getLinkProperties(network) ?: return null
        for (addr in props.linkAddresses) {
            val host = addr.address.hostAddress ?: continue
            if (host.startsWith(CAMERA_SUBNET_PREFIX) && host != CAMERA_COMMAND_HOST) {
                return host
            }
        }
        return null
    }

    private fun readConnectedSsid(context: Context): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
            val fromCaps = sanitizeSsid((caps?.transportInfo as? android.net.wifi.WifiInfo)?.ssid)
            if (fromCaps != null) return fromCaps
        }
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE)
            as? WifiManager ?: return null
        @Suppress("DEPRECATION")
        return sanitizeSsid(wifi.connectionInfo?.ssid)
    }

    private fun sanitizeSsid(raw: String?): String? {
        val clean = raw?.trim()?.removeSurrounding("\"")?.trim().orEmpty()
        if (clean.isEmpty() ||
            clean.equals("<unknown ssid>", ignoreCase = true) ||
            clean.equals("unknown ssid", ignoreCase = true)
        ) {
            return null
        }
        return clean
    }

    private fun ssidMatches(context: Context, expected: String): Boolean {
        val current = readConnectedSsid(context) ?: return false
        return current.equals(expected.trim(), ignoreCase = true)
    }

    /// One-line network state for logcat: adb logcat -s CameraWifiHelper
    fun logSnapshot(context: Context, reason: String) {
        if (!BuildConfig.DEBUG) return
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        val ssid = readConnectedSsid(context)
        @Suppress("DEPRECATION")
        val wifiIpInt = (context.getSystemService(Context.WIFI_SERVICE) as? WifiManager)
            ?.connectionInfo?.ipAddress
        val wifiIp = if (wifiIpInt != null && wifiIpInt != 0) {
            listOf(
                wifiIpInt and 0xff,
                wifiIpInt shr 8 and 0xff,
                wifiIpInt shr 16 and 0xff,
                wifiIpInt shr 24 and 0xff,
            ).joinToString(".")
        } else {
            "none"
        }
        val resolvedIp = clientIpOnCameraSubnet(context) ?: "none"
        val active = cm?.activeNetwork
        val nets = buildString {
            if (cm == null) {
                append("no-cm")
                return@buildString
            }
            for (network in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                val props = cm.getLinkProperties(network) ?: continue
                val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                val cell = caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
                val addrs = props.linkAddresses.joinToString(",") {
                    it.address.hostAddress ?: "?"
                }
                append(" [net=$network wifi=$wifi cell=$cell ip={$addrs}]")
            }
        }
        logI(
            "SNAPSHOT reason=$reason ssid=$ssid wifiIp=$wifiIp resolvedIp=$resolvedIp "
                + "expectedSsid=$expectedCameraSsid activeNet=$active "
                + "cameraNet=$cameraNetwork joinInFlight=${joinInFlight.get()} "
                + "persistentCb=${persistentNetworkCallback != null} nets=$nets",
        )
    }

    fun bindProcessToCameraNetwork(context: Context): Boolean =
        bindProcessToCameraSubnet(context)

    fun bindProcessToCameraSubnet(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: run {
                logW("bind: ConnectivityManager unavailable")
                return false
            }
        val remembered = cameraNetwork
        if (remembered != null && networkHasCameraSubnet(cm, remembered)) {
            val ok = cm.bindProcessToNetwork(remembered)
            logI("bind: remembered network=$remembered ok=$ok")
            return ok
        }
        val found = findCameraNetwork(cm)
        if (found == null) {
            logW("bind: no camera network in allNetworks")
            logSnapshot(context, "bind:no-network")
            return false
        }
        cameraNetwork = found
        val ok = cm.bindProcessToNetwork(found)
        logI("bind: found network=$found ok=$ok")
        return ok
    }

    /// TCP probe on the bound camera Wi‑Fi (validates routing before Dart Socket.connect).
    fun probeCameraTcp(
        context: Context,
        host: String = CAMERA_COMMAND_HOST,
        port: Int = CAMERA_COMMAND_PORT,
        timeoutMs: Int = 5000,
    ): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        if (!bindProcessToCameraSubnet(context)) {
            logW("probeCameraTcp: bindProcessToNetwork failed")
            return false
        }
        val clientIp = clientIpOnCameraSubnet(context)
        val network = cameraNetwork ?: findCameraNetwork(cm)
        if (network != null) {
            try {
                network.socketFactory.createSocket().use { socket ->
                    socket.connect(InetSocketAddress(host, port), timeoutMs)
                    logI("probeCameraTcp OK via network factory clientIp=$clientIp")
                    return true
                }
            } catch (error: Exception) {
                logW("probeCameraTcp network factory failed: ${error.message}")
            }
        }
        if (clientIp == null) return false
        return try {
            Socket().use { socket ->
                socket.bind(InetSocketAddress(clientIp, 0))
                socket.connect(InetSocketAddress(host, port), timeoutMs)
                logI("probeCameraTcp OK via bound socket clientIp=$clientIp")
                true
            }
        } catch (error: Exception) {
            logW("probeCameraTcp bound socket failed: ${error.message}")
            false
        }
    }

    /// Release held camera Wi‑Fi network (call on Disconnect).
    fun releaseHeldNetwork(context: Context) {
        logI("releaseHeldNetwork")
        logSnapshot(context, "release:before")
        activeTimeout?.let { mainHandler.removeCallbacks(it) }
        activeTimeout = null
        activeCallback = null
        joinInFlight.set(false)
        persistentNetworkCallback?.let { callback ->
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            try {
                cm?.unregisterNetworkCallback(callback)
            } catch (_: IllegalArgumentException) {
            }
        }
        persistentNetworkCallback = null
        cameraNetwork = null
        expectedCameraSsid = null
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        cm?.bindProcessToNetwork(null)
        logSnapshot(context, "release:after")
    }

    /// Keep process on the camera AP (no internet) — stops Huawei routing TCP via mobile data.
    /// Only used when already associated; never call while switching networks (causes dialog loops).
    private fun bindExistingCameraWifi(context: Context): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return false
        val found = findCameraNetwork(cm) ?: return false
        rememberCameraNetwork(context, found)
        return cm.bindProcessToNetwork(found)
    }

    private fun findCameraNetwork(cm: ConnectivityManager): Network? {
        for (network in cm.allNetworks) {
            if (networkHasCameraSubnet(cm, network)) return network
        }
        return null
    }

    private fun networkHasCameraSubnet(cm: ConnectivityManager, network: Network): Boolean {
        val caps = cm.getNetworkCapabilities(network) ?: return false
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return false
        val props = cm.getLinkProperties(network) ?: return false
        for (addr in props.linkAddresses) {
            val host = addr.address.hostAddress ?: continue
            if (host.startsWith(CAMERA_SUBNET_PREFIX) && host != CAMERA_COMMAND_HOST) {
                return true
            }
        }
        return false
    }

    private fun rememberCameraNetwork(context: Context, network: Network?) {
        if (network == null) return
        cameraNetwork = network
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        cm?.bindProcessToNetwork(network)
    }

    fun connect(
        activity: FlutterActivity,
        ssid: String,
        password: String?,
        onResult: (Map<String, Any?>) -> Unit,
    ) {
        val trimmed = ssid.trim()
        if (trimmed.isEmpty()) {
            onResult(mapOf("ok" to false, "error" to "Wi‑Fi name (SSID) is empty"))
            return
        }
        if (!joinInFlight.compareAndSet(false, true)) {
            onResult(mapOf("ok" to false, "error" to "Wi‑Fi join already in progress"))
            return
        }
        fun complete(result: Map<String, Any?>) {
            joinInFlight.set(false)
            onResult(result)
        }

        // Manual or prior join: bind only — never re-open Wi‑Fi (Huawei dialog loop).
        if (alreadyOnCameraAp(activity, trimmed)) {
            val bound = bindExistingCameraWifi(activity)
            complete(
                mapOf(
                    "ok" to true,
                    "already" to true,
                    "client_ip" to clientIpOnCameraSubnet(activity),
                    "bound" to bound,
                ),
            )
            return
        }
        if (!hasJoinPermissions(activity)) {
            joinInFlight.set(false)
            complete(
                mapOf(
                    "ok" to false,
                    "error" to "Allow Location (or Nearby Wi‑Fi) permission, then tap Connect again",
                    "needs_permission" to true,
                ),
            )
            return
        }
        cancelActiveRequest()
        expectedCameraSsid = trimmed
        // Android 10+ (device): system Wi‑Fi sheet (open AP = no passphrase).
        // Android 9 and below: legacy addNetwork still works for open camera AP.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // Second guard: do not open the system Wi‑Fi sheet if already on camera AP.
            if (alreadyOnCameraAp(activity, trimmed)) {
                val bound = bindExistingCameraWifi(activity)
                complete(
                    mapOf(
                        "ok" to true,
                        "already" to true,
                        "client_ip" to clientIpOnCameraSubnet(activity),
                        "bound" to bound,
                    ),
                )
                return
            }
            connectQPlus(activity, trimmed, password, ::complete)
        } else {
            connectLegacy(activity, trimmed, password, ::complete)
        }
    }

    fun cancelActiveRequest() {
        activeTimeout?.let { mainHandler.removeCallbacks(it) }
        activeTimeout = null
        activeCallback = null
    }

    fun hasJoinPermissions(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.NEARBY_WIFI_DEVICES,
            ) == PackageManager.PERMISSION_GRANTED
        }
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.ACCESS_FINE_LOCATION,
        ) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
    }

    fun requiredJoinPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun connectQPlus(
        activity: FlutterActivity,
        ssid: String,
        password: String?,
        onResult: (Map<String, Any?>) -> Unit,
    ) {
        val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val specifierBuilder = WifiNetworkSpecifier.Builder().setSsid(ssid)
        if (!password.isNullOrEmpty()) {
            specifierBuilder.setWpa2Passphrase(password)
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .setNetworkSpecifier(specifierBuilder.build())
            .build()

        val finished = AtomicBoolean(false)
        var callback: ConnectivityManager.NetworkCallback? = null
        fun finish(result: Map<String, Any?>) {
            if (!finished.compareAndSet(false, true)) return
            activeTimeout?.let { mainHandler.removeCallbacks(it) }
            activeTimeout = null
            activeCallback = null
            if (result["ok"] != true) {
                callback?.let {
                    try {
                        cm.unregisterNetworkCallback(it)
                    } catch (_: IllegalArgumentException) {
                    }
                }
                if (persistentNetworkCallback === callback) {
                    persistentNetworkCallback = null
                }
            } else {
                // Keep network request alive — unregistering drops the camera AP on Android 10+.
                persistentNetworkCallback = callback
            }
            mainHandler.post { onResult(result) }
        }

        callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                rememberCameraNetwork(activity, network)
                waitForSubnet(activity, ssid, 30_000L) { ip ->
                    if (ip != null) {
                        val bound = bindProcessToCameraSubnet(activity)
                        finish(
                            mapOf(
                                "ok" to true,
                                "client_ip" to ip,
                                "method" to "network_specifier",
                                "bound" to bound,
                            ),
                        )
                    } else {
                        finish(
                            mapOf(
                                "ok" to false,
                                "error" to "Joined Wi‑Fi but no 192.168.42.x yet — "
                                    + "turn off mobile data and retry",
                            ),
                        )
                    }
                }
            }

            override fun onUnavailable() {
                finish(
                    mapOf(
                        "ok" to false,
                        "error" to "Wi‑Fi join cancelled or unavailable",
                    ),
                )
            }
        }
        activeCallback = callback

        activeTimeout = Runnable {
            finish(
                mapOf(
                    "ok" to false,
                    "error" to "Timed out joining camera Wi‑Fi",
                ),
            )
        }
        mainHandler.postDelayed(activeTimeout!!, 35_000L)

        try {
            cm.requestNetwork(request, callback!!, mainHandler, 30_000)
        } catch (error: Exception) {
            finish(mapOf("ok" to false, "error" to (error.message ?: "$error")))
        }
    }

    @Suppress("DEPRECATION")
    private fun connectLegacy(
        activity: FlutterActivity,
        ssid: String,
        password: String?,
        onResult: (Map<String, Any?>) -> Unit,
    ) {
        val wifi = activity.applicationContext.getSystemService(Context.WIFI_SERVICE)
            as? WifiManager
        if (wifi == null) {
            onResult(mapOf("ok" to false, "error" to "WifiManager unavailable"))
            return
        }
        if (!wifi.isWifiEnabled) {
            @Suppress("DEPRECATION")
            wifi.isWifiEnabled = true
        }

        val quotedSsid = "\"$ssid\""
        @Suppress("DEPRECATION")
        var netId = wifi.configuredNetworks
            ?.firstOrNull { it.SSID == quotedSsid }
            ?.networkId
            ?: -1
        if (netId == -1) {
            val conf = WifiConfiguration().apply {
                SSID = quotedSsid
                if (password.isNullOrEmpty()) {
                    allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
                } else {
                    preSharedKey = "\"$password\""
                }
            }
            netId = wifi.addNetwork(conf)
        }
        if (netId == -1) {
            onResult(mapOf("ok" to false, "error" to "Could not add camera Wi‑Fi network"))
            return
        }
        // Do not disconnect when already on the camera AP — that triggers Huawei confirm loops.
        if (!ssidMatches(activity, ssid)) {
            @Suppress("DEPRECATION")
            wifi.disconnect()
        }
        @Suppress("DEPRECATION")
        val enabled = wifi.enableNetwork(netId, true)
        @Suppress("DEPRECATION")
        wifi.reconnect()
        if (!enabled) {
            onResult(mapOf("ok" to false, "error" to "Could not enable camera Wi‑Fi network"))
            return
        }
        waitForSubnet(activity, ssid, 35_000L) { ip ->
            if (ip != null) {
                bindExistingCameraWifi(activity)
                onResult(
                    mapOf(
                        "ok" to true,
                        "client_ip" to ip,
                        "method" to "legacy",
                        "bound" to bindProcessToCameraSubnet(activity),
                    ),
                )
            } else {
                onResult(
                    mapOf(
                        "ok" to false,
                        "error" to "Timed out on camera Wi‑Fi — check SSID, turn off mobile data, "
                            + "or connect manually in system Wi‑Fi settings",
                    ),
                )
            }
        }
    }

    private fun waitForSubnet(
        context: Context,
        expectedSsid: String,
        timeoutMs: Long,
        onDone: (String?) -> Unit,
    ) {
        val started = System.currentTimeMillis()
        fun poll() {
            val ip = clientIpOnCameraSubnet(context)
            if (ip != null && (readConnectedSsid(context) == null || ssidMatches(context, expectedSsid))) {
                onDone(ip)
                return
            }
            if (System.currentTimeMillis() - started >= timeoutMs) {
                val currentSsid = readConnectedSsid(context)
                logW(
                    "waitForSubnet timeout expected=$expectedSsid current=$currentSsid",
                )
                onDone(null)
                return
            }
            mainHandler.postDelayed({ poll() }, 500L)
        }
        poll()
    }

    const val REQUEST_JOIN_WIFI = 9001
}

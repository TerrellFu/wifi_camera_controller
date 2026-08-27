package com.example.wifi_camera_controller

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.PowerManager
import androidx.core.app.ActivityCompat
import com.example.wifi_camera_controller.BuildConfig
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "wifi_camera_controller/wifi"
    private val latencyLabChannelName = "wifi_camera_controller/latency_lab"
    private val vsyncProbeChannelName = "wifi_camera_controller/vsync_probe"
    private var wifiLock: WifiManager.WifiLock? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var pendingWifiResult: MethodChannel.Result? = null
    private var pendingWifiSsid: String? = null
    private var pendingWifiPassword: String? = null
    private var latencyLabChannel: MethodChannel? = null
    private var latencyLabReceiver: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (BuildConfig.DEBUG) {
            latencyLabChannel = MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                latencyLabChannelName,
            )
            registerLatencyLabReceiver()
            VsyncLatencyProbe.attach(
                MethodChannel(
                    flutterEngine.dartExecutor.binaryMessenger,
                    vsyncProbeChannelName,
                ),
            )
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (BuildConfig.DEBUG) {
                    android.util.Log.i(
                        "WifiCameraConnect",
                        "channel ${call.method} args=${call.arguments}",
                    )
                }
                when (call.method) {
                    "getSsid" -> result.success(readSsid())
                    "isOnCameraSubnet" -> {
                        CameraWifiHelper.clearJoinState()
                        result.success(CameraWifiHelper.isOnCameraSubnet(this))
                    }
                    "getClientIp" -> {
                        CameraWifiHelper.clearJoinState()
                        result.success(CameraWifiHelper.clientIpOnCameraSubnet(this))
                    }
                    "prepareCameraRoute" -> {
                        CameraWifiHelper.logSnapshot(this, "prepareCameraRoute:before")
                        CameraWifiHelper.clearJoinState()
                        val ok = CameraWifiHelper.bindProcessToCameraSubnet(this)
                        val ip = CameraWifiHelper.clientIpOnCameraSubnet(this)
                        val ssid = CameraWifiHelper.connectedSsid(this)
                        CameraWifiHelper.logSnapshot(
                            this,
                            "prepareCameraRoute:after bound=$ok ip=$ip ssid=$ssid",
                        )
                        result.success(
                            mapOf(
                                "bound" to ok,
                                "client_ip" to ip,
                                "ssid" to ssid,
                            ),
                        )
                    }
                    "logNetworkSnapshot" -> {
                        val reason = call.arguments?.toString() ?: "dart"
                        CameraWifiHelper.logSnapshot(this, reason)
                        result.success(
                            mapOf(
                                "ssid" to CameraWifiHelper.connectedSsid(this),
                                "client_ip" to CameraWifiHelper.clientIpOnCameraSubnet(this),
                                "on_camera_subnet" to CameraWifiHelper.isOnCameraSubnet(this),
                            ),
                        )
                    }
                    "openWifiSettings" -> {
                        startActivity(
                            android.content.Intent(
                                android.provider.Settings.ACTION_WIFI_SETTINGS,
                            ).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success(null)
                    }
                    "bindToCameraNetwork" -> {
                        val ok = CameraWifiHelper.bindProcessToCameraSubnet(this)
                        result.success(ok)
                    }
                    "probeCameraTcp" -> {
                        val args = call.arguments as? Map<*, *>
                        val host = args?.get("host")?.toString()
                            ?: CameraWifiHelper.CAMERA_COMMAND_HOST
                        val port = (args?.get("port") as? Number)?.toInt()
                            ?: CameraWifiHelper.CAMERA_COMMAND_PORT
                        val ok = CameraWifiHelper.probeCameraTcp(this, host, port)
                        result.success(ok)
                    }
                    "connectToCameraWifi" -> {
                        val args = call.arguments as? Map<*, *>
                        val ssid = args?.get("ssid")?.toString() ?: ""
                        val password = args?.get("password")?.toString()
                        connectToCameraWifi(ssid, password, result)
                    }
                    "bindCameraNetwork" -> {
                        val ok = CameraWifiHelper.bindProcessToCameraNetwork(this)
                        result.success(ok)
                    }
                    "releaseCameraNetwork" -> {
                        CameraWifiHelper.releaseHeldNetwork(this)
                        result.success(null)
                    }
                    "setStreaming" -> {
                        val active = call.arguments as? Boolean ?: false
                        setStreaming(active)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun registerLatencyLabReceiver() {
        if (latencyLabReceiver != null) return
        val filter = IntentFilter(LATENCY_LAB_ACTION)
        latencyLabReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action != LATENCY_LAB_ACTION) return
                val cmd = intent.getStringExtra(EXTRA_LATENCY_CMD) ?: return
                val channel = latencyLabChannel ?: return
                if (BuildConfig.DEBUG) {
                    android.util.Log.i("LatencyLab", "broadcast cmd=$cmd")
                }
                channel.invokeMethod(cmd, null, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        android.util.Log.i("LatencyLab", "cmd=$cmd ok=$result")
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?,
                    ) {
                        android.util.Log.w(
                            "LatencyLab",
                            "cmd=$cmd error=$errorCode $errorMessage",
                        )
                    }

                    override fun notImplemented() {
                        android.util.Log.w("LatencyLab", "cmd=$cmd notImplemented")
                    }
                })
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(
                latencyLabReceiver,
                filter,
                Context.RECEIVER_EXPORTED,
            )
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(latencyLabReceiver, filter)
        }
    }

    companion object {
        const val LATENCY_LAB_ACTION =
            "com.example.wifi_camera_controller.LATENCY_LAB"
        const val EXTRA_LATENCY_CMD = "cmd"
    }

    private fun connectToCameraWifi(
        ssid: String,
        password: String?,
        result: MethodChannel.Result,
    ) {
        if (!CameraWifiHelper.hasJoinPermissions(this)) {
            pendingWifiResult = result
            pendingWifiSsid = ssid
            pendingWifiPassword = password
            ActivityCompat.requestPermissions(
                this,
                CameraWifiHelper.requiredJoinPermissions(),
                CameraWifiHelper.REQUEST_JOIN_WIFI,
            )
            return
        }
        CameraWifiHelper.connect(this, ssid, password) { map ->
            result.success(map)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != CameraWifiHelper.REQUEST_JOIN_WIFI) return

        val pending = pendingWifiResult ?: return
        pendingWifiResult = null
        val ssid = pendingWifiSsid.orEmpty()
        val password = pendingWifiPassword
        pendingWifiSsid = null
        pendingWifiPassword = null

        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        if (!granted) {
            pending.success(
                mapOf(
                    "ok" to false,
                    "error" to "Allow Location (or Nearby Wi‑Fi) in system settings, then tap Connect again",
                    "needs_permission" to true,
                ),
            )
            return
        }
        CameraWifiHelper.connect(this, ssid, password) { map ->
            pending.success(map)
        }
    }

    private fun setStreaming(active: Boolean) {
        if (active) acquireStreamLocks() else releaseStreamLocks()
    }

    private fun acquireStreamLocks() {
        if (wifiLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wifi != null) {
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                @Suppress("DEPRECATION")
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifiLock = wifi.createWifiLock(mode, "wifi_camera_rtsp").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
        if (pm != null && wakeLock?.isHeld != true) {
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "wifi_camera:rtsp",
            ).apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    private fun releaseStreamLocks() {
        try {
            if (wifiLock?.isHeld == true) wifiLock?.release()
        } catch (_: RuntimeException) {
        }
        wifiLock = null
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: RuntimeException) {
        }
        wakeLock = null
    }

    override fun onDestroy() {
        latencyLabReceiver?.let {
            try {
                unregisterReceiver(it)
            } catch (_: IllegalArgumentException) {
            }
        }
        latencyLabReceiver = null
        latencyLabChannel = null
        VsyncLatencyProbe.detach()
        CameraWifiHelper.cancelActiveRequest()
        releaseStreamLocks()
        super.onDestroy()
    }

    private fun readSsid(): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE)
                as? ConnectivityManager
            val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
            val fromCaps = sanitize((caps?.transportInfo as? WifiInfo)?.ssid)
            if (fromCaps != null) return fromCaps
        }
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE)
            as? WifiManager ?: return null
        @Suppress("DEPRECATION")
        return sanitize(wifi.connectionInfo?.ssid)
    }

    private fun sanitize(raw: String?): String? {
        val clean = raw?.trim()?.removeSurrounding("\"")?.trim().orEmpty()
        if (clean.isEmpty() ||
            clean.equals("<unknown ssid>", ignoreCase = true) ||
            clean.equals("unknown ssid", ignoreCase = true)
        ) {
            return null
        }
        return clean
    }
}

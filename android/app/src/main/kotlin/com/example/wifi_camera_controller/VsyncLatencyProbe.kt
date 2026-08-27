package com.example.wifi_camera_controller

import android.os.SystemClock
import android.view.Choreographer
import com.example.wifi_camera_controller.BuildConfig
import io.flutter.plugin.common.MethodChannel

/// Layer ⑥ — mpv position advance → next display vsync (native).
object VsyncLatencyProbe {
    private var channel: MethodChannel? = null
    private var armedAtUptimeMs: Long = 0
    private var running = false

    private val choreographer = Choreographer.getInstance()
    private val frameCallback: Choreographer.FrameCallback =
        object : Choreographer.FrameCallback {
            override fun doFrame(frameTimeNanos: Long) {
                if (!running) return
                val armed = armedAtUptimeMs
                if (armed > 0) {
                    val lagMs = (SystemClock.uptimeMillis() - armed).toInt()
                    armedAtUptimeMs = 0
                    channel?.invokeMethod("onVsync", lagMs)
                    if (BuildConfig.DEBUG) {
                        android.util.Log.i("VsyncProbe", "pos→vsync=${lagMs}ms")
                    }
                }
                choreographer.postFrameCallback(this)
            }
        }

    fun attach(channel: MethodChannel) {
        if (!BuildConfig.DEBUG) return
        this.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "arm" -> {
                    armedAtUptimeMs = SystemClock.uptimeMillis()
                    result.success(null)
                }
                "start" -> {
                    if (!running) {
                        running = true
                        choreographer.postFrameCallback(frameCallback)
                    }
                    result.success(null)
                }
                "stop" -> {
                    running = false
                    armedAtUptimeMs = 0
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        if (!running) {
            running = true
            choreographer.postFrameCallback(frameCallback)
        }
    }

    fun detach() {
        running = false
        armedAtUptimeMs = 0
        channel?.setMethodCallHandler(null)
        channel = null
    }
}

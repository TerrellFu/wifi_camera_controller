import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../video/rtsp_display_latency.dart';
import '../video/rtsp_latency_lab.dart';

const _channelName = 'wifi_camera_controller/vsync_probe';

/// Native Choreographer probe — position advance → next vsync.
class VsyncLatencyProbe {
  VsyncLatencyProbe(this._tracker);

  final RtspDisplayPathLatencyTracker _tracker;
  static const _channel = MethodChannel(_channelName);
  var _started = false;

  Future<void> start() async {
    if (!kRtspLatencyLab || _started) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onVsync') {
        final lag = call.arguments;
        if (lag is int) {
          _tracker.noteNativeVsync(lag);
        }
      }
      return null;
    });
    await _channel.invokeMethod<void>('start');
    _started = true;
    rtspLabLog('vsync probe started');
  }

  Future<void> stop() async {
    if (!_started) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
    _channel.setMethodCallHandler(null);
    _started = false;
  }

  Future<void> armFromPositionAdvance() async {
    if (!_started) return;
    try {
      await _channel.invokeMethod<void>('arm');
    } catch (_) {}
  }
}

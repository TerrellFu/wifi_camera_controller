import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app/app_dependencies.dart';
import '../video/rtsp_hwdec_ab.dart';
import '../video/rtsp_latency_lab.dart';
import '../video/rtsp_video_player_adapter.dart';

const _channelName = 'wifi_camera_controller/latency_lab';

/// ADB (debug build, preview running, after startup-trim):
/// `adb shell am broadcast -a com.example.wifi_camera_controller.LATENCY_LAB --es cmd flush_mpv`
/// `adb shell am broadcast -a com.example.wifi_camera_controller.LATENCY_LAB --es cmd snapshot`
void registerRtspLatencyLabChannel() {
  if (!kRtspLatencyLab) return;
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

  const channel = MethodChannel(_channelName);
  channel.setMethodCallHandler((call) async {
    final adapter = AppDependencies.videoPlayerAdapter;
    if (adapter is! RtspVideoPlayerAdapter) {
      rtspLabLog('${call.method}: skip (not RtspVideoPlayerAdapter)');
      return {'ok': false, 'error': 'not_rtsp_adapter'};
    }
    switch (call.method) {
      case 'flush_mpv':
        await adapter.runManualMpvFlush();
        return {'ok': true};
      case 'snapshot':
        return await adapter.collectLatencySnapshot();
      case 'status':
        return await adapter.collectLatencySnapshot(brief: true);
      default:
        rtspLabLog('${call.method}: not implemented');
        return {'ok': false, 'error': 'unknown_cmd'};
    }
  });

  rtspLabLog(
    'channel ready ($_channelName) '
    'tcp_camera=${rtspTcpRcvBufLabel(cameraSide: true)} '
    'tcp_client=${rtspTcpRcvBufLabel(cameraSide: false)} '
    'hwdec_ab=${rtspHwdecAbLabel}',
  );
  logRtspHwdecAbProfile();
}

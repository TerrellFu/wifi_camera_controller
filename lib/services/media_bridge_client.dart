import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/video_config.dart';

/// Result of `GET /status` on the Web Media Bridge.
class MediaBridgeStatus {
  const MediaBridgeStatus({
    required this.running,
    required this.available,
    this.detail,
    this.webrtcUrl,
    this.rtspPulling,
  });

  final bool running;
  final bool available;
  final String? detail;
  final String? webrtcUrl;
  final bool? rtspPulling;

  factory MediaBridgeStatus.unreachable() => const MediaBridgeStatus(
        running: false,
        available: false,
        detail: 'unreachable',
      );

  factory MediaBridgeStatus.fromJson(Map<String, dynamic> json) {
    final status = '${json['status'] ?? ''}'.toLowerCase();
    final available = json['available'] == true ||
        json['available'] == 'true' ||
        json['available'] == 1;
    return MediaBridgeStatus(
      running: status == 'running',
      available: available,
      detail: json['detail']?.toString(),
      webrtcUrl: json['webrtc_url']?.toString(),
      rtspPulling: json['rtsp_pulling'] == true,
    );
  }
}

/// Polls / controls the Windows Web Media Bridge (status + RTSP pull).
class MediaBridgeClient {
  MediaBridgeClient({
    this.statusUrl = VideoConfig.mediaBridgeStatusUrl,
    this.rtspStopUrl = VideoConfig.mediaBridgeRtspStopUrl,
    this.rtspStartUrl = VideoConfig.mediaBridgeRtspStartUrl,
    http.Client? httpClient,
  }) : _http = httpClient ?? http.Client();

  final String statusUrl;
  final String rtspStopUrl;
  final String rtspStartUrl;
  final http.Client _http;

  Future<MediaBridgeStatus> fetchStatus({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final response = await _http.get(Uri.parse(statusUrl)).timeout(timeout);
      if (response.statusCode != 200) {
        return MediaBridgeStatus.unreachable();
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return MediaBridgeStatus.fromJson(decoded);
      }
      if (decoded is Map) {
        return MediaBridgeStatus.fromJson(
          decoded.map((k, v) => MapEntry('$k', v)),
        );
      }
      return MediaBridgeStatus.unreachable();
    } catch (_) {
      return MediaBridgeStatus.unreachable();
    }
  }

  /// Ask MediaMTX to detach the camera RTSP source (stops TCP to camera).
  Future<bool> stopRtspPull({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    return _postAction(rtspStopUrl, timeout: timeout, label: 'rtsp/stop');
  }

  /// Re-attach MediaMTX RTSP pull from the camera.
  Future<bool> startRtspPull({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    return _postAction(rtspStartUrl, timeout: timeout, label: 'rtsp/start');
  }

  Future<bool> _postAction(
    String url, {
    required Duration timeout,
    required String label,
  }) async {
    try {
      // ignore: avoid_print
      print('MediaBridge POST $label');
      final response = await _http
          .post(Uri.parse(url), headers: const {'Content-Type': 'application/json'})
          .timeout(timeout);
      if (response.statusCode != 200) {
        // ignore: avoid_print
        print('MediaBridge $label HTTP ${response.statusCode}: ${response.body}');
        return false;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['success'] == true) {
        return true;
      }
      // ignore: avoid_print
      print('MediaBridge $label body: ${response.body}');
      return false;
    } catch (error) {
      // ignore: avoid_print
      print('MediaBridge $label failed: $error');
      return false;
    }
  }
}

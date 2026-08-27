/// Bridge `GET /wifi` snapshot for the Connect page.
class WifiConnectStatus {
  const WifiConnectStatus({
    required this.platform,
    required this.wifiConnected,
    required this.onCameraWifi,
    required this.cameraReachable,
    required this.sessionConnected,
    this.currentSsid,
    this.known,
  });

  final String platform;
  final String? currentSsid;
  final bool wifiConnected;
  final bool onCameraWifi;
  final bool cameraReachable;
  final bool sessionConnected;
  final KnownCameraInfo? known;

  bool get hasKnownCamera => known != null && known!.ssid.isNotEmpty;

  /// Show device card as available for Start Session.
  bool get deviceReady =>
      hasKnownCamera && (onCameraWifi || cameraReachable);

  factory WifiConnectStatus.fromJson(Map<String, dynamic> json) {
    final knownRaw = json['known'];
    return WifiConnectStatus(
      platform: '${json['platform'] ?? ''}',
      currentSsid: _emptyToNull(json['current_ssid'] ?? json['currentSsid']),
      wifiConnected: json['wifi_connected'] == true ||
          json['wifiConnected'] == true,
      onCameraWifi:
          json['on_camera_wifi'] == true || json['onCameraWifi'] == true,
      cameraReachable: json['camera_reachable'] == true ||
          json['cameraReachable'] == true,
      sessionConnected: json['session_connected'] == true ||
          json['sessionConnected'] == true,
      known: knownRaw is Map
          ? KnownCameraInfo.fromJson(Map<String, dynamic>.from(knownRaw))
          : null,
    );
  }

  static String? _emptyToNull(Object? value) {
    final s = '${value ?? ''}'.trim();
    return s.isEmpty ? null : s;
  }
}

class KnownCameraInfo {
  const KnownCameraInfo({
    required this.ssid,
    required this.commandIp,
    required this.commandPort,
    required this.displayName,
  });

  final String ssid;
  final String commandIp;
  final int commandPort;
  final String displayName;

  factory KnownCameraInfo.fromJson(Map<String, dynamic> json) {
    return KnownCameraInfo(
      ssid: '${json['ssid'] ?? ''}'.trim(),
      commandIp: '${json['command_ip'] ?? json['commandIp'] ?? ''}'.trim(),
      commandPort: json['command_port'] is int
          ? json['command_port'] as int
          : int.tryParse('${json['command_port'] ?? ''}') ?? 7878,
      displayName:
          '${json['display_name'] ?? json['displayName'] ?? 'Camera'}'.trim(),
    );
  }
}

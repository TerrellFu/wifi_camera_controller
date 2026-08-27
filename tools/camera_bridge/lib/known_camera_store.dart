import 'dart:convert';
import 'dart:io';

/// Last successful camera Wi‑Fi / command endpoint (Bridge-local).
class KnownCamera {
  KnownCamera({
    required this.ssid,
    required this.commandIp,
    required this.commandPort,
    required this.displayName,
    required this.savedAt,
  });

  final String ssid;
  final String commandIp;
  final int commandPort;
  final String displayName;
  final DateTime savedAt;

  Map<String, dynamic> toJson() => {
        'ssid': ssid,
        'command_ip': commandIp,
        'command_port': commandPort,
        'display_name': displayName,
        'saved_at': savedAt.toIso8601String(),
      };

  factory KnownCamera.fromJson(Map<String, dynamic> json) {
    return KnownCamera(
      ssid: '${json['ssid'] ?? ''}'.trim(),
      commandIp: '${json['command_ip'] ?? json['commandIp'] ?? ''}'.trim(),
      commandPort: json['command_port'] is int
          ? json['command_port'] as int
          : int.tryParse('${json['command_port'] ?? ''}') ?? 7878,
      displayName:
          '${json['display_name'] ?? json['displayName'] ?? 'Camera'}'.trim(),
      savedAt: DateTime.tryParse('${json['saved_at'] ?? ''}') ?? DateTime.now(),
    );
  }
}

/// Persist [KnownCamera] under %LOCALAPPDATA%/wifi_camera_bridge/.
class KnownCameraStore {
  KnownCameraStore();

  File get _file {
    final base = Platform.environment['LOCALAPPDATA'];
    final dir = Directory(
      base == null || base.isEmpty
          ? '${Directory.systemTemp.path}${Platform.pathSeparator}wifi_camera_bridge'
          : '$base${Platform.pathSeparator}wifi_camera_bridge',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}known_camera.json');
  }

  KnownCamera? load() {
    try {
      final file = _file;
      if (!file.existsSync()) return null;
      final map = jsonDecode(file.readAsStringSync());
      if (map is! Map) return null;
      final known = KnownCamera.fromJson(Map<String, dynamic>.from(map));
      if (known.ssid.isEmpty || known.commandIp.isEmpty) return null;
      return known;
    } catch (error) {
      print('KnownCameraStore load failed: $error');
      return null;
    }
  }

  Future<void> save(KnownCamera known) async {
    final file = _file;
    await file.writeAsString(
      const JsonEncoder.withIndent(' ').convert(known.toJson()),
    );
    print('Known camera saved → ${file.path} ssid=${known.ssid}');
  }
}

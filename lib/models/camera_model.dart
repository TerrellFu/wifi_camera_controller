/// Connection lifecycle for camera discovery / link.
enum CameraConnectionStatus {
  disconnected,
  searching,
  connecting,
  connected,
  error,
}

class CameraModel {
  const CameraModel({
    required this.id,
    required this.name,
    required this.ip,
    required this.connectionStatus,
    required this.battery,
    required this.storage,
    required this.wifiSignal,
    required this.temperature,
  });

  final String id;
  final String name;
  final String ip;
  final CameraConnectionStatus connectionStatus;
  final int battery;
  final String storage;
  final String wifiSignal;
  final int temperature;

  bool get isConnected =>
      connectionStatus == CameraConnectionStatus.connected;

  String get connectionStatusLabel {
    switch (connectionStatus) {
      case CameraConnectionStatus.disconnected:
        return 'Disconnected';
      case CameraConnectionStatus.searching:
        return 'Searching';
      case CameraConnectionStatus.connecting:
        return 'Connecting';
      case CameraConnectionStatus.connected:
        return 'Connected';
      case CameraConnectionStatus.error:
        return 'Error';
    }
  }

  CameraModel copyWith({
    String? id,
    String? name,
    String? ip,
    CameraConnectionStatus? connectionStatus,
    int? battery,
    String? storage,
    String? wifiSignal,
    int? temperature,
  }) {
    return CameraModel(
      id: id ?? this.id,
      name: name ?? this.name,
      ip: ip ?? this.ip,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      battery: battery ?? this.battery,
      storage: storage ?? this.storage,
      wifiSignal: wifiSignal ?? this.wifiSignal,
      temperature: temperature ?? this.temperature,
    );
  }
}

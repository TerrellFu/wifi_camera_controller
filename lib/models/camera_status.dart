/// Live device status from Camera-X1 (TCP msg_id 11).
class CameraStatus {
  const CameraStatus({
    required this.brand,
    required this.model,
    required this.fwVersion,
    required this.batteryLevel,
    required this.totalStorage,
    required this.freeStorage,
    required this.usbConnected,
    required this.chargingStatus,
    this.cameraState,
  });

  final String brand;
  final String model;
  final String fwVersion;

  /// Camera battery grade in range 0–5 (not a percentage).
  final int batteryLevel;

  /// Raw storage values from camera (kilobytes).
  final int totalStorage;
  final int freeStorage;
  final int usbConnected;
  final int chargingStatus;

  /// Operating mode from msg_id 11 (`idle` / `prerecording` / `recording` / …).
  ///
  /// May reflect a transitional value while exiting Playback / Adjust / Settings;
  /// only treat as settled after those exits complete (e.g. on Home enter).
  final String? cameraState;

  static const int maxBatteryLevel = 5;
  static const int _kbPerGb = 1024 * 1024;

  /// Camera reports storage in KB → convert to GB.
  double get totalGB => totalStorage / _kbPerGb;

  double get freeGB => freeStorage / _kbPerGb;

  String get displayName => '$brand $model'.trim();

  String get batteryLabel {
    final level = batteryLevel.clamp(0, maxBatteryLevel);
    return '$level/$maxBatteryLevel';
  }

  String get storageLabel =>
      '${freeGB.toStringAsFixed(1)} / ${totalGB.toStringAsFixed(1)} GB';

  CameraStatus copyWith({
    String? brand,
    String? model,
    String? fwVersion,
    int? batteryLevel,
    int? totalStorage,
    int? freeStorage,
    int? usbConnected,
    int? chargingStatus,
    String? cameraState,
  }) {
    return CameraStatus(
      brand: brand ?? this.brand,
      model: model ?? this.model,
      fwVersion: fwVersion ?? this.fwVersion,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      totalStorage: totalStorage ?? this.totalStorage,
      freeStorage: freeStorage ?? this.freeStorage,
      usbConnected: usbConnected ?? this.usbConnected,
      chargingStatus: chargingStatus ?? this.chargingStatus,
      cameraState: cameraState ?? this.cameraState,
    );
  }

  factory CameraStatus.fromJson(Map<String, dynamic> json) {
    int asInt(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse('$value') ?? 0;
    }

    String? asState(dynamic value) {
      if (value == null) return null;
      final text = '$value'.trim();
      return text.isEmpty ? null : text;
    }

    return CameraStatus(
      brand: '${json['brand'] ?? ''}',
      model: '${json['model'] ?? ''}',
      fwVersion: '${json['fw_ver'] ?? json['fwVersion'] ?? ''}',
      batteryLevel: asInt(json['battery_level'] ?? json['batteryLevel']),
      totalStorage: asInt(json['total_storage'] ?? json['totalStorage']),
      freeStorage: asInt(json['free_storage'] ?? json['freeStorage']),
      usbConnected: asInt(json['usb_connect'] ?? json['usbConnected']),
      chargingStatus: asInt(json['charging_status'] ?? json['chargingStatus']),
      cameraState: asState(json['camera_state'] ?? json['cameraState']),
    );
  }
}

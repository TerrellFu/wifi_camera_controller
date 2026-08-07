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
      '${freeGB.toStringAsFixed(1)}GB / ${totalGB.toStringAsFixed(1)}GB';

  factory CameraStatus.fromJson(Map<String, dynamic> json) {
    int asInt(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      return int.tryParse('$value') ?? 0;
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
    );
  }
}

/// Camera operating mode from async `state_change` notifications (msg_id 7).
///
/// - [prerecording]: live / menu — safe for Record and Window Adjust
/// - [idle]: FolderList / Playback mode
/// - [recording]: actively recording video
/// - [unknown]: not yet observed
enum CameraOperatingMode {
  unknown,
  idle,
  prerecording,
  recording,
  other,
}

extension CameraOperatingModeX on CameraOperatingMode {
  String get wireName {
    switch (this) {
      case CameraOperatingMode.idle:
        return 'idle';
      case CameraOperatingMode.prerecording:
        return 'prerecording';
      case CameraOperatingMode.recording:
        return 'recording';
      case CameraOperatingMode.unknown:
        return 'unknown';
      case CameraOperatingMode.other:
        return 'other';
    }
  }

  static CameraOperatingMode fromParam(Object? param) {
    final raw = '$param'.trim().toLowerCase();
    switch (raw) {
      case 'idle':
        return CameraOperatingMode.idle;
      case 'prerecording':
        return CameraOperatingMode.prerecording;
      case 'recording':
        return CameraOperatingMode.recording;
      case '':
      case 'null':
        return CameraOperatingMode.unknown;
      default:
        return CameraOperatingMode.other;
    }
  }
}

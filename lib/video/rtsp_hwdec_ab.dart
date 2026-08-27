import 'package:media_kit_video/media_kit_video.dart';

import 'rtsp_latency_lab.dart';

/// Compile-time hwdec A/B (debug only). Unset = soft decode (control arm).
///
/// ```bash
/// # B: MediaCodec copy-back (recommended first on Mate 10)
/// flutter run --debug --dart-define=RTSP_HWDEC_AB=mediacodec-copy
///
/// # Other B variants:
/// # --dart-define=RTSP_HWDEC_AB=mediacodec
/// # --dart-define=RTSP_HWDEC_AB=mediacodec-embed
/// ```
const _hwdecAbRaw = String.fromEnvironment('RTSP_HWDEC_AB', defaultValue: '');

enum RtspHwdecAbMode {
  /// Control arm: `hwdec=no`, `vo=gpu`.
  soft,

  /// `hwdec=mediacodec-copy`, `vo=gpu`.
  mediacodecCopy,

  /// `hwdec=mediacodec`, `vo=gpu`.
  mediacodec,

  /// `vo=mediacodec_embed` (Mate 10 often black-screens).
  mediacodecEmbed,
}

bool get rtspHwdecAbEnabled =>
    kRtspLatencyLab && _hwdecAbRaw.trim().isNotEmpty;

RtspHwdecAbMode get rtspHwdecAbMode {
  switch (_hwdecAbRaw.trim().toLowerCase()) {
    case 'mediacodec-copy':
    case 'mediacodeccopy':
      return RtspHwdecAbMode.mediacodecCopy;
    case 'mediacodec':
      return RtspHwdecAbMode.mediacodec;
    case 'mediacodec-embed':
    case 'mediacodec_embed':
      return RtspHwdecAbMode.mediacodecEmbed;
    default:
      return RtspHwdecAbMode.soft;
  }
}

String get rtspHwdecAbLabel {
  if (!rtspHwdecAbEnabled) return 'soft';
  switch (rtspHwdecAbMode) {
    case RtspHwdecAbMode.soft:
      return 'soft';
    case RtspHwdecAbMode.mediacodecCopy:
      return 'mediacodec-copy';
    case RtspHwdecAbMode.mediacodec:
      return 'mediacodec';
    case RtspHwdecAbMode.mediacodecEmbed:
      return 'mediacodec-embed';
  }
}

VideoControllerConfiguration rtspHwdecVideoControllerConfiguration() {
  switch (rtspHwdecAbMode) {
    case RtspHwdecAbMode.soft:
      return const VideoControllerConfiguration(
        vo: 'gpu',
        hwdec: 'no',
        enableHardwareAcceleration: false,
      );
    case RtspHwdecAbMode.mediacodecCopy:
      return const VideoControllerConfiguration(
        vo: 'gpu',
        hwdec: 'mediacodec-copy',
        enableHardwareAcceleration: true,
      );
    case RtspHwdecAbMode.mediacodec:
      return const VideoControllerConfiguration(
        vo: 'gpu',
        hwdec: 'mediacodec',
        enableHardwareAcceleration: true,
      );
    case RtspHwdecAbMode.mediacodecEmbed:
      return const VideoControllerConfiguration(
        vo: 'mediacodec_embed',
        hwdec: 'mediacodec',
        enableHardwareAcceleration: true,
        androidAttachSurfaceAfterVideoParameters: true,
      );
  }
}

/// mpv `hwdec` property for [_applyLiveRtspProperties].
String get rtspHwdecMpvProperty {
  switch (rtspHwdecAbMode) {
    case RtspHwdecAbMode.soft:
      return 'no';
    case RtspHwdecAbMode.mediacodecCopy:
      return 'mediacodec-copy';
    case RtspHwdecAbMode.mediacodec:
    case RtspHwdecAbMode.mediacodecEmbed:
      return 'mediacodec';
  }
}

void logRtspHwdecAbProfile() {
  if (!kRtspLatencyLab) return;
  final cfg = rtspHwdecVideoControllerConfiguration();
  rtspLabLog(
    'hwdec-ab=${rtspHwdecAbLabel} '
    'vo=${cfg.vo} hwdec=${cfg.hwdec} '
    'hw_accel=${cfg.enableHardwareAcceleration}',
  );
  if (rtspHwdecAbEnabled) {
    rtspLabLog(
      'hwdec-ab: test from Record (visible preview); '
      'confirm log hwdec-current != no',
    );
  }
}

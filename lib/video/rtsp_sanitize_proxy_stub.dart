import 'rtsp_sanitize.dart';
import 'rtsp_startup_profile.dart';

/// Web / non-IO stub — player talks to the camera URL directly.
class RtspSanitizeProxy {
  RtspSanitizeProxy({RtspStartupProfile? profile});

  Future<String> start(String cameraUrl) async => cameraUrl;

  Future<void> stop() async {}

  double get rtpDriftMs => 0;

  double get latestMediaSec => 0;

  int? get lastIngressLagMs => null;

  int? get ingressLagEmaMs => null;

  int get maxIngressLagMs => 0;

  int? get lastIdrIngressLagMs => null;

  RtspPixelLatencySample takePixelLatencySample() => const RtspPixelLatencySample();

  int? get lastRtpToPixelMs => null;

  int? get lastIdrToPixelMs => null;

  int get recvFrameCount => 0;

  int get spliceQueueFrames => 0;

  int get spliceQueueBytes => 0;

  void resetPipelineFrameCounts() {}

  int? get lastFrameToPixelMs => null;

  int? get lastGopWallMs => null;

  double? get lastGopMediaMs => null;

  void resetRtpClockAnchor() {}
}

RtspSanitizeProxy createRtspSanitizeProxy({RtspStartupProfile? profile}) =>
    RtspSanitizeProxy(profile: profile);

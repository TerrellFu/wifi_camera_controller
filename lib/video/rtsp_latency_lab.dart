/// Debug-only RTSP latency layer tests (mpv / proxy / TCP / …).
const kRtspLatencyLab = !bool.fromEnvironment('dart.vm.product');

const _defaultTcpRcvBufBytes = 64 * 1024;

/// `--dart-define=RTSP_TCP_RCVBUF_KB=8` sets both camera + client sides.
/// Override one side: `RTSP_TCP_CAMERA_RCVBUF_KB` / `RTSP_TCP_CLIENT_RCVBUF_KB`.
int rtspTcpRcvBufBytes({required bool cameraSide}) {
  if (!cameraSide) {
    const clientKb = int.fromEnvironment(
      'RTSP_TCP_CLIENT_RCVBUF_KB',
      defaultValue: -1,
    );
    if (clientKb >= 0) return clientKb * 1024;
  } else {
    const cameraKb = int.fromEnvironment(
      'RTSP_TCP_CAMERA_RCVBUF_KB',
      defaultValue: -1,
    );
    if (cameraKb >= 0) return cameraKb * 1024;
  }
  const bothKb = int.fromEnvironment('RTSP_TCP_RCVBUF_KB', defaultValue: -1);
  if (bothKb >= 0) return bothKb * 1024;
  return _defaultTcpRcvBufBytes;
}

String rtspTcpRcvBufLabel({required bool cameraSide}) {
  final bytes = rtspTcpRcvBufBytes(cameraSide: cameraSide);
  return '${bytes ~/ 1024}KB';
}

void rtspLabLog(String message) {
  if (!kRtspLatencyLab) return;
  // ignore: avoid_print
  print('LATENCY-LAB $message');
}

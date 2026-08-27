import 'package:flutter/foundation.dart';

/// Drift / periodic RTSP diagnostics. Off in release builds.
const kRtspDriftDiag = kDebugMode;

void rtspDriftLog(String message) {
  if (!kRtspDriftDiag) return;
  // ignore: avoid_print
  print(message);
}

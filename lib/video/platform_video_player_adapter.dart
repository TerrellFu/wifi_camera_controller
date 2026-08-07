import 'package:flutter/foundation.dart';

import 'mock_video_player_adapter.dart';
import 'rtsp_video_player_adapter.dart';
import 'video_player_adapter.dart';
import 'web_video_player_adapter.dart';

/// Platform default player:
/// - Web Phone Shell (Chrome) → [WebVideoPlayerAdapter] (RTSP via Media Bridge)
/// - Android → [RtspVideoPlayerAdapter] (native RTSP)
/// - others → [MockVideoPlayerAdapter]
///
/// Important: Flutter Web often reports [TargetPlatform.android], so [kIsWeb]
/// must be checked first.
VideoPlayerAdapter createPlatformVideoPlayerAdapter() {
  if (kIsWeb) {
    return WebVideoPlayerAdapter();
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    return RtspVideoPlayerAdapter();
  }
  return MockVideoPlayerAdapter();
}

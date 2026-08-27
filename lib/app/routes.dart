import 'package:flutter/material.dart';

import '../pages/connect/connect_page.dart';
import '../pages/events/event_mock_page.dart';
import '../pages/feature/mock_feature_page.dart';
import '../pages/home/home_page.dart';
import '../pages/live/live_view_page.dart';
import '../pages/playback/playback_page.dart';
import '../pages/playback/video_download_page.dart';
import '../pages/player/video_player_page.dart';
import '../pages/record/record_page.dart';
import '../pages/settings/settings_page.dart';
import '../pages/window/window_adjust_page.dart';

class AppRoutes {
  static const String root = '/';
  static const String home = '/home';
  static const String live = '/live';
  static const String playback = '/playback';
  static const String download = '/playback/download';
  static const String player = '/player';
  static const String settings = '/settings';
  static const String record = '/record';
  static const String window = '/window';
  static const String connect = '/connect';
  static const String featureMock = '/feature_mock';
  static const String eventMock = '/event_mock';

  /// Routes that support landscape chrome (Record / Window / Player).
  static const Set<String> landscapeRoutes = {
    record,
    window,
    player,
  };

  static bool allowsLandscape(String? routeName) {
    if (routeName == null || routeName.isEmpty) return false;
    return landscapeRoutes.contains(routeName);
  }

  static Map<String, WidgetBuilder> get routes => {
        root: (context) => const HomePage(),
        home: (context) => const HomePage(),
        live: (context) => const LiveViewPage(),
        playback: (context) => const PlaybackPage(),
        download: (context) => const VideoDownloadPage(),
        player: (context) => const VideoPlayerPage(),
        settings: (context) => const SettingsPage(),
        record: (context) => const RecordPage(),
        window: (context) => const WindowAdjustPage(),
        connect: (context) => const ConnectPage(),
        featureMock: (context) => const MockFeaturePage(),
        eventMock: (context) => const EventMockPage(),
      };
}

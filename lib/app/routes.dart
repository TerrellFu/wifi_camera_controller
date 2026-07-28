import 'package:flutter/material.dart';

import '../pages/connect/connect_page.dart';
import '../pages/home/home_page.dart';
import '../pages/playback/playback_page.dart';
import '../pages/player/video_player_page.dart';
import '../pages/record/record_page.dart';
import '../pages/settings/settings_page.dart';
import '../pages/window/window_adjust_page.dart';

class AppRoutes {
  static const String root = '/';
  static const String home = '/home';
  static const String playback = '/playback';
  static const String player = '/player';
  static const String settings = '/settings';
  static const String record = '/record';
  static const String window = '/window';
  static const String connect = '/connect';

  static Map<String, WidgetBuilder> get routes => {
        root: (context) => const HomePage(),
        home: (context) => const HomePage(),
        playback: (context) => const PlaybackPage(),
        player: (context) => const VideoPlayerPage(),
        settings: (context) => const SettingsPage(),
        record: (context) => const RecordPage(),
        window: (context) => const WindowAdjustPage(),
        connect: (context) => const ConnectPage(),
      };
}

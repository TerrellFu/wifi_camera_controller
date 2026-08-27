export 'android_session_connect.dart' show AndroidSessionConnect;

import 'android_session_connect.dart';

/// Android: on cold start, try START_SESSION if already on camera Wi‑Fi.
Future<void> tryAndroidLaunchSession() => AndroidSessionConnect.tryOnLaunch();

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app.dart';
import 'app/app_dependencies.dart';
import 'bootstrap/android_launch_connect.dart';
import 'bootstrap/configure_control_plane.dart';
import 'bootstrap/rtsp_latency_lab_channel.dart';
import 'util/release_quiet.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installReleaseQuietLogging();

  await runReleaseQuiet(_startApp);
}

Future<void> _startApp() async {
  // Required by package:media_kit (Android RTSP). Harmless on Chrome.
  MediaKit.ensureInitialized();

  // Force-register bundled Roboto before first frame (Camera AP has no CDN).
  await _loadBundledFonts();

  // Control plane:
  // - Web → Camera Bridge (HTTP/SSE)
  // - Android / desktop → on-device CameraTcpClient (dart:io)
  configureControlPlane();

  // Media plane:
  // - Chrome Web Phone Shell → WebVideoPlayerAdapter + Web Media Bridge
  // - Android → RtspVideoPlayerAdapter
  if (kIsWeb) {
    AppDependencies.useWebPhoneShellMedia();
  } else {
    AppDependencies.configureVideo();
    registerRtspLatencyLabChannel();
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
  }

  await AppDependencies.startCameraEvents();

  await tryAndroidLaunchSession();

  runApp(const CameraControllerApp());
}

Future<void> _loadBundledFonts() async {
  // Regular face is enough to get glyphs on screen; weights still come from
  // pubspec asset registration when the engine loads family variants.
  for (final family in ['Roboto', 'AppSans']) {
    try {
      final loader = FontLoader(family)
        ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
      await loader.load();
    } catch (error) {
      // ignore: avoid_print
      print('Bundled font load failed ($family): $error');
    }
  }
}

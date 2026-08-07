import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'app/app.dart';
import 'app/app_dependencies.dart';
import 'services/bridge_camera_event_service.dart';
import 'services/bridge_camera_service.dart';
import 'services/mock_camera_event_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Required by package:media_kit (Android RTSP). Harmless on Chrome.
  MediaKit.ensureInitialized();

  // Force-register bundled Roboto before first frame (Camera AP has no CDN).
  await _loadBundledFonts();

  // Control plane: real Camera-X1 Session via Camera Bridge.
  // Chrome Event Mock page uses Mock events; Bridge SSE for native later.
  AppDependencies.configure(
    cameraService: BridgeCameraService(),
    cameraEventService:
        kIsWeb ? MockCameraEventService() : BridgeCameraEventService(),
  );

  // Media plane:
  // - Chrome Web Phone Shell → WebVideoPlayerAdapter + Web Media Bridge
  // - Android → RtspVideoPlayerAdapter
  if (kIsWeb) {
    AppDependencies.useWebPhoneShellMedia();
  } else {
    AppDependencies.configureVideo();
  }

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

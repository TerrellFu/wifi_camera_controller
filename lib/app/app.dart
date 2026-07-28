import 'package:flutter/material.dart';

import '../platform/web/web_preview_host.dart';
import 'layout_orientation.dart';
import 'routes.dart';
import 'theme.dart';

class CameraControllerApp extends StatefulWidget {
  const CameraControllerApp({super.key});

  @override
  State<CameraControllerApp> createState() => _CameraControllerAppState();
}

class _CameraControllerAppState extends State<CameraControllerApp> {
  /// Driven by Web Preview chrome only — not App business state.
  bool _isLandscape = false;

  @override
  Widget build(BuildContext context) {
    return LayoutOrientation(
      isLandscape: _isLandscape,
      child: MaterialApp(
        title: 'WiFi Camera Controller',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: AppColors.background,
          colorScheme: const ColorScheme.dark(
            primary: AppColors.accent,
            secondary: AppColors.connected,
            surface: AppColors.surface,
            error: AppColors.record,
          ),
          appBarTheme: const AppBarTheme(
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.textPrimary,
            elevation: 0,
          ),
        ),
        initialRoute: AppRoutes.root,
        routes: AppRoutes.routes,
        builder: (context, child) {
          // Web Preview Layer — remove WebPreviewHost for mobile packaging.
          return WebPreviewHost(
            isLandscape: _isLandscape,
            onOrientationChanged: (value) {
              setState(() => _isLandscape = value);
            },
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}

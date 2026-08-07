import 'package:flutter/foundation.dart';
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
  String? _currentRoute = AppRoutes.root;
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  late final _RouteTracker _routeTracker = _RouteTracker(
    onRouteChanged: (name) {
      final next = name ?? AppRoutes.root;
      if (next == _currentRoute) return;
      _currentRoute = next;
      // Navigator is locked during didPush/didPop — defer setState.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_isLandscape && !AppRoutes.allowsLandscape(_currentRoute)) {
          setState(() => _isLandscape = false);
        } else {
          setState(() {});
        }
      });
    },
  );

  bool get _landscapeAllowed => AppRoutes.allowsLandscape(_currentRoute);

  void _setLandscape(bool value) {
    if (value && !_landscapeAllowed) return;
    if (_isLandscape == value) return;
    setState(() => _isLandscape = value);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutOrientation(
      isLandscape: _isLandscape,
      setLandscape: _setLandscape,
      child: MaterialApp(
        title: 'WiFi Camera Controller',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navKey,
        navigatorObservers: [_routeTracker],
        theme: ThemeData(
          useMaterial3: true,
          brightness: Brightness.dark,
          scaffoldBackgroundColor: AppColors.background,
          // Bundled Roboto — also registered as AppSans; works offline on Camera AP.
          fontFamily: 'Roboto',
          textTheme: ThemeData(brightness: Brightness.dark).textTheme.apply(
            fontFamily: 'Roboto',
            bodyColor: AppColors.textPrimary,
            displayColor: AppColors.textPrimary,
          ),
          primaryTextTheme:
              ThemeData(brightness: Brightness.dark).primaryTextTheme.apply(
            fontFamily: 'Roboto',
          ),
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
            titleTextStyle: TextStyle(
              fontFamily: 'Roboto',
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w600,
            ),
          ),
          // Phone Shell: skip push/pop animations so mode switches feel instant.
          pageTransitionsTheme: kIsWeb
              ? PageTransitionsTheme(
                  builders: {
                    for (final platform in TargetPlatform.values)
                      platform: const _NoAnimationPageTransitionsBuilder(),
                  },
                )
              : const PageTransitionsTheme(),
        ),
        locale: const Locale('en', 'US'),
        supportedLocales: const [Locale('en', 'US')],
        initialRoute: AppRoutes.root,
        routes: AppRoutes.routes,
        builder: (context, child) {
          // Web Preview Layer — remove WebPreviewHost for mobile packaging.
          return WebPreviewHost(
            isLandscape: _isLandscape,
            landscapeAllowed: _landscapeAllowed,
            onOrientationChanged: _setLandscape,
            child: child ?? const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}

class _RouteTracker extends NavigatorObserver {
  _RouteTracker({required this.onRouteChanged});

  final ValueChanged<String?> onRouteChanged;

  void _notify(Route<dynamic>? route) {
    onRouteChanged(route?.settings.name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _notify(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _notify(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _notify(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _notify(previousRoute);
  }
}

class _NoAnimationPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoAnimationPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

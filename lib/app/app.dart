import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/web/web_preview_host.dart';
import 'app_dependencies.dart';
import 'layout_orientation.dart';
import 'routes.dart';
import 'theme.dart';

class CameraControllerApp extends StatefulWidget {
  const CameraControllerApp({super.key});

  @override
  State<CameraControllerApp> createState() => _CameraControllerAppState();
}

class _CameraControllerAppState extends State<CameraControllerApp>
    with WidgetsBindingObserver {
  /// Driven by Web Preview chrome only — not App business state.
  bool _isLandscape = false;
  String? _currentRoute = AppRoutes.root;
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  int _seenConnectionLostSeq = 0;

  late final _RouteTracker _routeTracker = _RouteTracker(
    onRouteChanged: (name) {
      final previous = _currentRoute;
      final next = name ?? AppRoutes.root;
      if (next == _currentRoute) return;
      _currentRoute = next;
      _applyDeviceOrientation();
      _stopAndroidRtspIfLeavingKeepZone(previous, next);
      _warmAndroidRtspIfNeeded(next);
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

  static const _androidRtspKeepRoutes = {
    AppRoutes.root,
    AppRoutes.home,
    AppRoutes.record,
    AppRoutes.window,
    AppRoutes.live,
  };

  void _stopAndroidRtspIfLeavingKeepZone(String? previous, String next) {
    if (kIsWeb) return;
    if (!_androidRtspKeepRoutes.contains(previous)) return;
    if (_androidRtspKeepRoutes.contains(next)) return;
    // ignore: avoid_print
    print('Leaving $previous → $next — releasing Android RTSP');
    unawaited(
      AppDependencies.cameraLiveManager.stopPreview(releaseRemote: true),
    );
  }

  void _warmAndroidRtspIfNeeded(String next) {
    if (kIsWeb) return;
    if (next != AppRoutes.home && next != AppRoutes.root) return;
    if (!AppDependencies.statusManager.isConnected) return;
    // Home page also listens for prerecording; only warm when already settled.
    if (!AppDependencies.cameraModeManager.isPrerecording) return;
    unawaited(AppDependencies.cameraLiveManager.warmPreview());
  }

  /// Phone only: portrait-only pages stay portrait; Record / Window / Player may rotate.
  void _applyDeviceOrientation() {
    if (kIsWeb) return;
    if (AppRoutes.allowsLandscape(_currentRoute)) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
    } else {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
    }
  }

  void _setLandscape(bool value) {
    if (value && !_landscapeAllowed) return;
    if (_isLandscape == value) return;
    setState(() => _isLandscape = value);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyDeviceOrientation();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _seenConnectionLostSeq =
          AppDependencies.statusManager.connectionLostSeq;
      AppDependencies.statusManager.addListener(_onStatusChanged);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppDependencies.statusManager.removeListener(_onStatusChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Phone RTSP must drop before Chrome MediaMTX starts — two pulls freeze X1.
    // configChanges includes orientation, so rotate should not hit paused.
    if (kIsWeb) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      // ignore: avoid_print
      print('App $state — releasing Android RTSP');
      unawaited(
        AppDependencies.cameraLiveManager.stopPreview(releaseRemote: true),
      );
      return;
    }
    if (state == AppLifecycleState.resumed &&
        _androidRtspKeepRoutes.contains(_currentRoute) &&
        AppDependencies.statusManager.isConnected &&
        AppDependencies.cameraModeManager.isPrerecording) {
      unawaited(AppDependencies.cameraLiveManager.warmPreview());
    }
  }

  void _onStatusChanged() {
    final sm = AppDependencies.statusManager;
    final seq = sm.connectionLostSeq;
    if (seq <= _seenConnectionLostSeq) return;
    _seenConnectionLostSeq = seq;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _handleConnectionLostUi(sm.lastError);
    });
  }

  void _handleConnectionLostUi(String? message) {
    // Local player only. Web POST /rtsp/stop RSTs MediaMTX → Camera-X1 dies.
    unawaited(
      AppDependencies.cameraLiveManager.stopPreview(releaseRemote: !kIsWeb),
    );

    final route = _currentRoute;
    final stayOnPage = route == null ||
        route == AppRoutes.root ||
        route == AppRoutes.home ||
        route == AppRoutes.connect;
    if (!stayOnPage) {
      // ignore: avoid_print
      print('Connection lost on $route — returning to Home');
      _navKey.currentState?.popUntil((r) => r.isFirst);
    }

    final navContext = _navKey.currentContext;
    if (navContext != null && navContext.mounted) {
      final text = (message == null || message.isEmpty)
          ? 'Camera connection lost'
          : message;
      ScaffoldMessenger.of(navContext)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: const Duration(seconds: 4),
          ),
        );
    }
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
            centerTitle: true,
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
          final appChild = child ?? const SizedBox.shrink();
          if (!kIsWeb) return appChild;
          return WebPreviewHost(
            isLandscape: _isLandscape,
            landscapeAllowed: _landscapeAllowed,
            onOrientationChanged: _setLandscape,
            child: appChild,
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

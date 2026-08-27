import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Platform-agnostic layout orientation for adaptive page layouts.
///
/// Web Preview drives this via Portrait/Landscape chrome.
/// On a real phone, [isLandscapeOf] follows [MediaQuery], and the OS lock
/// comes from the current route (Home / Playback / Settings = portrait only;
/// Record / Window / Player may rotate).
///
/// Business pages may read this — they must not import `platform/web/*`.
class LayoutOrientation extends InheritedWidget {
  const LayoutOrientation({
    super.key,
    required this.isLandscape,
    required this.setLandscape,
    required super.child,
  });

  final bool isLandscape;

  /// Updates Web Preview chrome orientation (`true` = landscape). No-op on device.
  final ValueChanged<bool> setLandscape;

  static LayoutOrientation? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<LayoutOrientation>();
  }

  static bool isLandscapeOf(BuildContext context) {
    if (!kIsWeb) {
      return MediaQuery.orientationOf(context) == Orientation.landscape;
    }
    return maybeOf(context)?.isLandscape ?? false;
  }

  /// Web Preview: snap chrome back to portrait. Device: orientation follows the phone.
  static void ensurePortrait(BuildContext context) {
    if (!kIsWeb) return;
    final scope = maybeOf(context);
    if (scope != null && scope.isLandscape) {
      scope.setLandscape(false);
    }
  }

  @override
  bool updateShouldNotify(LayoutOrientation oldWidget) {
    return isLandscape != oldWidget.isLandscape ||
        setLandscape != oldWidget.setLandscape;
  }
}

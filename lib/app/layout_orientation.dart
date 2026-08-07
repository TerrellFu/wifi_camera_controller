import 'package:flutter/material.dart';

/// Platform-agnostic layout orientation for adaptive page layouts.
///
/// Web Preview may drive this value via Portrait/Landscape chrome.
/// Mobile builds typically leave [isLandscape] as false (or use device orientation later).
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

  /// Updates Web Preview / layout orientation (`true` = landscape).
  final ValueChanged<bool> setLandscape;

  static LayoutOrientation? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<LayoutOrientation>();
  }

  static bool isLandscapeOf(BuildContext context) {
    return maybeOf(context)?.isLandscape ?? false;
  }

  /// Force portrait (Home / Settings and when leaving landscape-only features).
  static void ensurePortrait(BuildContext context) {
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

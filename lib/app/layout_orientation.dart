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
    required super.child,
  });

  final bool isLandscape;

  static LayoutOrientation? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<LayoutOrientation>();
  }

  static bool isLandscapeOf(BuildContext context) {
    return maybeOf(context)?.isLandscape ?? false;
  }

  @override
  bool updateShouldNotify(LayoutOrientation oldWidget) {
    return isLandscape != oldWidget.isLandscape;
  }
}

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Locks a page body: no wheel / drag scroll and no scrollbar.
///
/// Use on Home / Player / Record / Window / Connect.
class NonScrollablePageBody extends StatelessWidget {
  const NonScrollablePageBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: const _NoScrollBehavior(),
      child: child,
    );
  }
}

class _NoScrollBehavior extends MaterialScrollBehavior {
  const _NoScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{};

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const NeverScrollableScrollPhysics();
  }

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// Web Preview Layer only — simulated phone bezel for Chrome / desktop.
///
/// Not used by Flutter Mobile App builds.
///
/// Layout contract:
/// - Outer size = content size + bezel on each side.
/// - [child] receives tight content constraints (390×780 portrait),
///   so pages layout against the phone viewport — not the browser window.
class PhoneFrame extends StatelessWidget {
  const PhoneFrame({
    super.key,
    required this.isLandscape,
    required this.child,
  });

  final bool isLandscape;
  final Widget child;

  static const double portraitWidth = 390;
  static const double portraitHeight = 780;
  static const double bezelWidth = 8;

  @override
  Widget build(BuildContext context) {
    final contentWidth = isLandscape ? portraitHeight : portraitWidth;
    final contentHeight = isLandscape ? portraitWidth : portraitHeight;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOut,
      width: contentWidth + bezelWidth * 2,
      height: contentHeight + bezelWidth * 2,
      padding: const EdgeInsets.all(bezelWidth),
      decoration: BoxDecoration(
        color: const Color(0xFF333943),
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 28,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: ColoredBox(
          color: AppColors.background,
          child: child,
        ),
      ),
    );
  }
}

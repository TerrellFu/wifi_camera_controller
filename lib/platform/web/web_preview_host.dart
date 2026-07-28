import 'package:flutter/material.dart';

import 'orientation_switch.dart';
import 'phone_frame.dart';

/// Hosts browser-only preview chrome around the real App navigator.
///
/// Phase 1 (Flutter Web) uses this host.
/// Phase 2 (Flutter Mobile) should mount pages without this wrapper.
class WebPreviewHost extends StatelessWidget {
  const WebPreviewHost({
    super.key,
    required this.isLandscape,
    required this.onOrientationChanged,
    required this.child,
  });

  final bool isLandscape;
  final ValueChanged<bool> onOrientationChanged;
  final Widget child;

  Size get _phoneSize {
    return Size(
      isLandscape ? PhoneFrame.portraitHeight : PhoneFrame.portraitWidth,
      isLandscape ? PhoneFrame.portraitWidth : PhoneFrame.portraitHeight,
    );
  }

  @override
  Widget build(BuildContext context) {
    final phoneSize = _phoneSize;
    final parentQuery = MediaQuery.of(context);

    return Material(
      color: const Color(0xFF050607),
      child: Column(
        children: [
          OrientationSwitch(
            isLandscape: isLandscape,
            onChanged: onOrientationChanged,
          ),
          Expanded(
            child: Padding(
              // Padding outside FittedBox so scale fits remaining viewport
              // without causing outer overflow / browser scrollbars.
              padding: const EdgeInsets.all(16),
              child: ClipRect(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    child: PhoneFrame(
                      isLandscape: isLandscape,
                      child: MediaQuery(
                        data: parentQuery.copyWith(
                          size: phoneSize,
                          padding: EdgeInsets.zero,
                          viewPadding: EdgeInsets.zero,
                          viewInsets: EdgeInsets.zero,
                          devicePixelRatio: parentQuery.devicePixelRatio,
                        ),
                        child: SizedBox(
                          width: phoneSize.width,
                          height: phoneSize.height,
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

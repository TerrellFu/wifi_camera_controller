import 'package:flutter/material.dart';

import 'orientation_switch.dart';
import 'phone_frame.dart';

/// Hosts browser-only preview chrome around the real App navigator.
///
/// Phase 1 (Flutter Web) uses this host.
/// Phase 2 (Flutter Mobile) should mount pages without this wrapper.
class WebPreviewHost extends StatefulWidget {
  const WebPreviewHost({
    super.key,
    required this.isLandscape,
    required this.onOrientationChanged,
    required this.child,
    this.landscapeAllowed = true,
  });

  final bool isLandscape;
  final bool landscapeAllowed;
  final ValueChanged<bool> onOrientationChanged;
  final Widget child;

  @override
  State<WebPreviewHost> createState() => _WebPreviewHostState();
}

class _WebPreviewHostState extends State<WebPreviewHost> {
  /// Chrome may request view focus before the phone frame is laid out;
  /// delay focus traversal until after the first frame.
  var _layoutReady = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _layoutReady = true);
    });
  }

  Size get _phoneSize {
    return Size(
      widget.isLandscape ? PhoneFrame.portraitHeight : PhoneFrame.portraitWidth,
      widget.isLandscape ? PhoneFrame.portraitWidth : PhoneFrame.portraitHeight,
    );
  }

  @override
  Widget build(BuildContext context) {
    final phoneSize = _phoneSize;
    final parentQuery = MediaQuery.of(context);

    // WidgetOrder avoids ReadingOrderTraversalPolicy reading rects before layout.
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: ExcludeFocus(
        excluding: !_layoutReady,
        child: Material(
          color: const Color(0xFF050607),
          child: Column(
            children: [
              OrientationSwitch(
                isLandscape: widget.isLandscape,
                landscapeAllowed: widget.landscapeAllowed,
                onChanged: widget.onOrientationChanged,
              ),
              Expanded(
                child: Padding(
                  // Tight around the phone — browser window is sized ~phone+chrome.
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: ClipRect(
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.contain,
                        alignment: Alignment.center,
                        child: PhoneFrame(
                          isLandscape: widget.isLandscape,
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
                              child: widget.child,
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
        ),
      ),
    );
  }
}

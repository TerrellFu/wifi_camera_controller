import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../features/window/window_adjust_controller.dart';
import '../../state/camera_feature_manager.dart';
import '../../state/camera_live_manager.dart';
import '../../widgets/live_preview_widget.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/window_adjust_control_widget.dart';

/// Window Adjust Feature — layout mirrors [RecordPage]; PTZ chrome differs.
class WindowAdjustPage extends StatefulWidget {
  const WindowAdjustPage({super.key});

  @override
  State<WindowAdjustPage> createState() => _WindowAdjustPageState();
}

class _WindowAdjustPageState extends State<WindowAdjustPage> {
  late final CameraFeatureManager _features;
  late final CameraLiveManager _live;
  late final WindowAdjustController _window;
  var _entered = false;
  var _leaving = false;
  String? _toastMessage;
  Timer? _toastTimer;

  /// Camera live preview is 16:9 — same as Record.
  static const double _previewAspectRatio = 16 / 9;

  @override
  void initState() {
    super.initState();
    _features = AppDependencies.cameraFeatureManager;
    _live = AppDependencies.cameraLiveManager;
    _window = _features.windowAdjustController;
    // Do not beginAwaitingFreshFrame here — Record→Adjust keeps a healthy
    // warm RTSP session; forced flush caused a useless spinner. LivePreview
    // arms await only when the session is missing/stale.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_enter());
    });
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  void _showPreviewToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toastMessage = message);
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toastMessage = null);
    });
  }

  Future<void> _enter() async {
    try {
      await _features
          .enterFeature(_window)
          .timeout(const Duration(seconds: 10));
      _entered = true;
    } on TimeoutException {
      _entered = true;
      if (mounted) {
        _showPreviewToast('Preview still starting');
      }
    } catch (error) {
      if (_features.currentFeature?.id == 'window') {
        _entered = true;
      } else if (mounted) {
        _showPreviewToast('Window Adjust enter failed');
      }
    }
    if (mounted) setState(() {});
  }

  /// Exit: light exit when no adjust commands; else pause → Adjust:Exit → resume → pop.
  Future<void> _handleBack() async {
    if (_leaving) return;
    _leaving = true;
    LayoutOrientation.ensurePortrait(context);
    try {
      await _features.requestExit().timeout(const Duration(seconds: 30));
    } catch (_) {}
    // Controller already waited for state_change→prerecording before resume.
    if (mounted) Navigator.of(context).pop();
  }

  Widget _previewSurface({required bool showBorder, required bool showStatus}) {
    return _WindowPreviewFrame(
      toastMessage: _toastMessage,
      showBorder: showBorder,
      window: _window,
      showStatus: showStatus,
      child: LivePreviewWidget(
        liveManager: _live,
        borderRadius: 0,
      ),
    );
  }

  Widget _windowControls({
    bool interceptPointers = false,
    bool translucentButtons = false,
  }) {
    final Widget child;
    if (!_entered) {
      child = const CircularProgressIndicator(
        key: AppKeys.windowEnterSpinner,
        color: AppColors.accent,
      );
    } else {
      child = WindowAdjustControlWidget(
        key: AppKeys.windowControls,
        controller: _window,
        translucentButtons: translucentButtons,
      );
    }
    if (interceptPointers) {
      return PointerInterceptor(child: child);
    }
    return child;
  }

  Widget _buildPortraitBody(BoxConstraints constraints) {
    const gap = 28.0;
    const controlsH = WindowAdjustControlWidget.preferredHeight;
    final maxPreviewH =
        (constraints.maxHeight - controlsH - gap).clamp(80.0, double.infinity);
    final idealPreviewH = constraints.maxWidth / _previewAspectRatio;
    final previewH =
        idealPreviewH > maxPreviewH ? maxPreviewH : idealPreviewH;

    return Column(
      children: [
        const Spacer(flex: 2),
        SizedBox(
          width: constraints.maxWidth,
          height: previewH,
          // Portrait AppBar already has the title — no overlay on preview.
          child: _previewSurface(showBorder: true, showStatus: false),
        ),
        const SizedBox(height: gap),
        SizedBox(
          height: controlsH,
          child: Center(child: _windowControls(interceptPointers: true)),
        ),
        const Spacer(flex: 3),
      ],
    );
  }

  /// Landscape: full-bleed preview; title centered; D-pad centered on grey plate.
  Widget _buildLandscapeBody() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: _previewSurface(showBorder: false, showStatus: false),
        ),
        Positioned(
          left: 8,
          top: 8,
          child: PointerInterceptor(
            child: Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                key: AppKeys.windowBack,
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => unawaited(_handleBack()),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 16,
          child: IgnorePointer(
            child: Text(
              'Window Adjust',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.95),
                fontSize: 16,
                fontWeight: FontWeight.w600,
                shadows: const [
                  Shadow(blurRadius: 6, color: Colors.black87),
                ],
              ),
            ),
          ),
        ),
        Center(
          child: PointerInterceptor(
            child: _windowControls(translucentButtons: true),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = LayoutOrientation.isLandscapeOf(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        key: AppKeys.windowPage,
        backgroundColor: AppColors.background,
        appBar: isLandscape
            ? null
            : AppBar(
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.textPrimary,
                title: const Text('Window Adjust'),
                leading: IconButton(
                  key: AppKeys.windowBack,
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => unawaited(_handleBack()),
                ),
              ),
        body: NonScrollablePageBody(
          child: SafeArea(
            left: false,
            right: false,
            top: !isLandscape,
            bottom: !isLandscape,
            child: isLandscape
                ? _buildLandscapeBody()
                : LayoutBuilder(
                    builder: (context, constraints) {
                      return _buildPortraitBody(constraints);
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class _WindowPreviewFrame extends StatelessWidget {
  const _WindowPreviewFrame({
    required this.child,
    required this.window,
    required this.showStatus,
    this.toastMessage,
    this.showBorder = true,
  });

  final String? toastMessage;
  final Widget child;
  final bool showBorder;
  final bool showStatus;
  final WindowAdjustController window;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (showStatus)
          ListenableBuilder(
            listenable: window,
            builder: (context, _) {
              final label = window.statusLabel;
              if (label.isEmpty) return const SizedBox.shrink();
              return Positioned(
                left: 10,
                top: 10,
                child: PointerInterceptor(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        label,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        if (toastMessage != null)
          Center(
            child: IgnorePointer(
              child: Material(
                color: Colors.black87,
                elevation: 4,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text(
                    toastMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (showBorder)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border, width: 1),
              ),
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../features/record/record_controller.dart';
import '../../features/record/record_state.dart';
import '../../state/camera_feature_manager.dart';
import '../../state/camera_live_manager.dart';
import '../../widgets/live_preview_widget.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/record_control_widget.dart';

/// Record Feature page — reuses [LivePreviewWidget], no custom player.
class RecordPage extends StatefulWidget {
  const RecordPage({super.key});

  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  late final CameraFeatureManager _features;
  late final CameraLiveManager _live;
  late final RecordController _record;
  var _entered = false;
  String? _toastMessage;
  Timer? _toastTimer;

  /// Camera live preview is 16:9 — size the frame to the video, not the page.
  static const double _previewAspectRatio = 16 / 9;

  @override
  void initState() {
    super.initState();
    _features = AppDependencies.cameraFeatureManager;
    _live = AppDependencies.cameraLiveManager;
    _record = _features.recordController;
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
          .enterFeature(_record)
          .timeout(const Duration(seconds: 10));
      _entered = true;
    } on TimeoutException {
      // Preview may already be up; unlock REC so the page is usable.
      _entered = true;
      if (mounted) {
        _showPreviewToast('Preview still starting');
      }
    } catch (error) {
      // Same Feature already active after a fast re-open.
      if (_features.currentFeature?.id == 'record') {
        _entered = true;
      } else if (mounted) {
        _showPreviewToast('Record enter failed');
      }
    }
    if (mounted) setState(() {});
  }

  bool get _isRecordingOrStarting =>
      _record.recordState == RecordState.recording ||
      _record.recordState == RecordState.starting ||
      _record.recordState == RecordState.stopping;

  bool get _canExitImmediately =>
      !_record.isBusy &&
      (_record.recordState == RecordState.idle ||
          _record.recordState == RecordState.error);

  /// Idle/error: pop first so Home appears immediately; clear feature async.
  Future<void> _handleBack() async {
    if (_isRecordingOrStarting) {
      _showPreviewToast('Stop recording first');
      return;
    }

    // Home must show in portrait after leaving a landscape Record session.
    LayoutOrientation.ensurePortrait(context);

    if (_canExitImmediately) {
      try {
        await _features
            .requestExit()
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
      if (mounted) Navigator.of(context).pop();
      return;
    }
    try {
      await _features
          .requestExit()
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // Timeout / error — still leave the page so Back always responds.
    }
    if (mounted) Navigator.of(context).pop();
  }

  Widget _previewSurface({required bool showBorder}) {
    return _RecordPreviewFrame(
      showBorder: showBorder,
      toastMessage: _toastMessage,
      record: _record,
      child: LivePreviewWidget(
        liveManager: _live,
        borderRadius: 0,
      ),
    );
  }

  Widget _recordControls({bool interceptPointers = false}) {
    final Widget child;
    if (!_entered) {
      child = const CircularProgressIndicator(
        key: AppKeys.recordEnterSpinner,
        color: AppColors.accent,
      );
    } else {
      child = RecordControlWidget(
        key: AppKeys.recordControls,
        controller: _record,
      );
    }
    // WebRTC iframe steals clicks under floating Flutter chrome.
    if (interceptPointers) {
      return PointerInterceptor(child: child);
    }
    return child;
  }

  Widget _buildPortraitBody(BoxConstraints constraints) {
    const gap = 28.0;
    const controlsH = RecordControlWidget.preferredHeight;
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
          child: _previewSurface(showBorder: true),
        ),
        const SizedBox(height: gap),
        SizedBox(
          height: controlsH,
          // Intercept in case the web iframe hit-target spills below the video.
          child: Center(child: _recordControls(interceptPointers: true)),
        ),
        const Spacer(flex: 3),
      ],
    );
  }

  /// Landscape: no AppBar — full-bleed preview with floating chrome.
  Widget _buildLandscapeBody() {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: _previewSurface(showBorder: false)),
        Positioned(
          left: 8,
          top: 8,
          child: PointerInterceptor(
            child: Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                key: AppKeys.recordBack,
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
          bottom: 16,
          child: Center(child: _recordControls(interceptPointers: true)),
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
        key: AppKeys.recordPage,
        backgroundColor: AppColors.background,
        appBar: isLandscape
            ? null
            : AppBar(
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.textPrimary,
                title: const Text('Record'),
                leading: IconButton(
                  key: AppKeys.recordBack,
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () {
                    unawaited(_handleBack());
                  },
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

/// Hairline outline + optional REC timer at preview top-right.
class _RecordPreviewFrame extends StatelessWidget {
  const _RecordPreviewFrame({
    required this.child,
    required this.record,
    this.toastMessage,
    this.showBorder = true,
  });

  final String? toastMessage;
  final Widget child;
  final bool showBorder;
  final RecordController record;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ListenableBuilder(
          listenable: record,
          builder: (context, _) {
            final recording = record.recordState == RecordState.recording ||
                record.recordState == RecordState.stopping;
            if (!recording) return const SizedBox.shrink();
            return Positioned(
              right: 12,
              top: 12,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text(
                    record.recordingElapsedLabel,
                    style: const TextStyle(
                      color: AppColors.record,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      letterSpacing: 0.4,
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
          ListenableBuilder(
            listenable: record,
            builder: (context, _) {
              final recording =
                  record.recordState == RecordState.recording ||
                      record.recordState == RecordState.stopping;
              return IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: recording ? AppColors.record : AppColors.border,
                      width: 1,
                    ),
                  ),
                  child: const SizedBox.expand(),
                ),
              );
            },
          ),
      ],
    );
  }
}

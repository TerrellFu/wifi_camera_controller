import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/preview_area.dart';

class WindowAdjustPage extends StatefulWidget {
  const WindowAdjustPage({super.key});

  @override
  State<WindowAdjustPage> createState() => _WindowAdjustPageState();
}

class _WindowAdjustPageState extends State<WindowAdjustPage> {
  int _offsetX = 0;
  int _offsetY = 0;
  double _zoom = 1.0;

  void _syncFromRepository() {
    final repo = AppDependencies.camera;
    setState(() {
      _offsetX = repo.offsetX;
      _offsetY = repo.offsetY;
      _zoom = repo.zoom;
    });
  }

  Future<void> _moveUp() async {
    await AppDependencies.camera.moveUp();
    _syncFromRepository();
  }

  Future<void> _moveDown() async {
    await AppDependencies.camera.moveDown();
    _syncFromRepository();
  }

  Future<void> _moveLeft() async {
    await AppDependencies.camera.moveLeft();
    _syncFromRepository();
  }

  Future<void> _moveRight() async {
    await AppDependencies.camera.moveRight();
    _syncFromRepository();
  }

  Future<void> _zoomIn() async {
    await AppDependencies.camera.zoomIn();
    _syncFromRepository();
  }

  Future<void> _zoomOut() async {
    await AppDependencies.camera.zoomOut();
    _syncFromRepository();
  }

  Widget _statusOverlay() {
    return Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            'X:$_offsetX  Y:$_offsetY  Zoom:${_zoom.toStringAsFixed(1)}x',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = LayoutOrientation.isLandscapeOf(context);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: isLandscape
          ? null
          : AppBar(
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.textPrimary,
              title: const Text('Window Adjust'),
            ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: isLandscape
              ? Row(
                  children: [
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: PreviewArea(
                              label: 'Preview Area',
                              maximized: true,
                              overlay: _statusOverlay(),
                            ),
                          ),
                          Positioned(
                            left: 8,
                            top: 8,
                            child: IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(
                                Icons.arrow_back,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 200,
                      color: AppColors.surface,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _PtzPad(
                            onUp: _moveUp,
                            onDown: _moveDown,
                            onLeft: _moveLeft,
                            onRight: _moveRight,
                            size: 160,
                          ),
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _PtzButton(
                                icon: Icons.add,
                                size: 52,
                                onPressed: _zoomIn,
                              ),
                              const SizedBox(width: 16),
                              _PtzButton(
                                icon: Icons.remove,
                                size: 52,
                                onPressed: _zoomOut,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      PreviewArea(
                        label: 'Preview Area',
                        overlay: _statusOverlay(),
                      ),
                      const Spacer(),
                      _PtzPad(
                        onUp: _moveUp,
                        onDown: _moveDown,
                        onLeft: _moveLeft,
                        onRight: _moveRight,
                      ),
                      const SizedBox(height: 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _PtzButton(
                            icon: Icons.add,
                            label: 'Zoom +',
                            onPressed: _zoomIn,
                          ),
                          const SizedBox(width: 36),
                          _PtzButton(
                            icon: Icons.remove,
                            label: 'Zoom -',
                            onPressed: _zoomOut,
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _PtzPad extends StatelessWidget {
  const _PtzPad({
    required this.onUp,
    required this.onDown,
    required this.onLeft,
    required this.onRight,
    this.size = 220,
  });

  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final double size;

  @override
  Widget build(BuildContext context) {
    final buttonSize = size < 200 ? 48.0 : 64.0;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 0,
            child: _PtzButton(
              icon: Icons.keyboard_arrow_up,
              size: buttonSize,
              onPressed: onUp,
            ),
          ),
          Positioned(
            left: 0,
            child: _PtzButton(
              icon: Icons.keyboard_arrow_left,
              size: buttonSize,
              onPressed: onLeft,
            ),
          ),
          Positioned(
            right: 0,
            child: _PtzButton(
              icon: Icons.keyboard_arrow_right,
              size: buttonSize,
              onPressed: onRight,
            ),
          ),
          Positioned(
            bottom: 0,
            child: _PtzButton(
              icon: Icons.keyboard_arrow_down,
              size: buttonSize,
              onPressed: onDown,
            ),
          ),
          Container(
            width: buttonSize - 8,
            height: buttonSize - 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.surfaceElevated,
              border: Border.all(color: AppColors.border),
            ),
            child: const Icon(
              Icons.control_camera,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _PtzButton extends StatelessWidget {
  const _PtzButton({
    required this.icon,
    required this.onPressed,
    this.label,
    this.size = 64,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String? label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: AppColors.surface,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.border, width: 1.5),
          ),
          child: Icon(icon, color: AppColors.textPrimary, size: size * 0.44),
        ),
      ),
    );

    if (label == null) return button;

    return Column(
      children: [
        button,
        const SizedBox(height: 8),
        Text(
          label!,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

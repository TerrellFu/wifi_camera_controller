import 'dart:async';

import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../features/window/window_adjust_controller.dart';
import '../models/adjust_direction.dart';

/// Direction pad for Window Adjust (tap = step, hold = continuous).
///
/// Four arrows only — no center button.
class WindowAdjustControlWidget extends StatelessWidget {
  const WindowAdjustControlWidget({
    super.key,
    required this.controller,
    this.translucentButtons = false,
  });

  final WindowAdjustController controller;

  /// Landscape: each arrow is grey translucent; pad area itself is clear.
  final bool translucentButtons;

  /// Outer pad size — larger so U/D/L/R sit further apart.
  static const double padSize = 236;

  /// Fixed control band height (portrait layout).
  static const double preferredHeight = padSize;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final enabled = !controller.isBusy;
        return SizedBox(
          height: preferredHeight,
          width: padSize,
          child: _PtzPad(
            size: padSize,
            enabled: enabled,
            continuous: controller.isContinuous,
            held: controller.heldDirection,
            translucentButtons: translucentButtons,
            onDown: controller.onDirectionDown,
            onUp: () => unawaited(controller.onDirectionUp()),
          ),
        );
      },
    );
  }
}

class _PtzPad extends StatelessWidget {
  const _PtzPad({
    required this.onDown,
    required this.onUp,
    required this.enabled,
    required this.held,
    required this.continuous,
    required this.translucentButtons,
    this.size = 236,
  });

  final ValueChanged<AdjustDirection> onDown;
  final VoidCallback onUp;
  final bool enabled;
  final AdjustDirection? held;
  final bool continuous;
  final bool translucentButtons;
  final double size;

  @override
  Widget build(BuildContext context) {
    final buttonSize = size < 200 ? 48.0 : 56.0;
    const inset = 2.0;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          for (final entry in [
            (
              Alignment.topCenter,
              AdjustDirection.up,
              Icons.keyboard_arrow_up,
              EdgeInsets.only(top: inset),
            ),
            (
              Alignment.centerLeft,
              AdjustDirection.left,
              Icons.keyboard_arrow_left,
              EdgeInsets.only(left: inset),
            ),
            (
              Alignment.centerRight,
              AdjustDirection.right,
              Icons.keyboard_arrow_right,
              EdgeInsets.only(right: inset),
            ),
            (
              Alignment.bottomCenter,
              AdjustDirection.down,
              Icons.keyboard_arrow_down,
              EdgeInsets.only(bottom: inset),
            ),
          ])
            Align(
              alignment: entry.$1,
              child: Padding(
                padding: entry.$4,
                child: _PtzButton(
                  icon: entry.$3,
                  size: buttonSize,
                  enabled: enabled,
                  direction: entry.$2,
                  parentHeld: held == entry.$2,
                  continuous: continuous && held == entry.$2,
                  translucent: translucentButtons,
                  onDown: onDown,
                  onUp: onUp,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Stateful so parent [ListenableBuilder] rebuilds do not drop the press gesture.
class _PtzButton extends StatefulWidget {
  const _PtzButton({
    required this.icon,
    required this.direction,
    required this.onDown,
    required this.onUp,
    required this.enabled,
    required this.parentHeld,
    required this.continuous,
    required this.translucent,
    this.size = 56,
  });

  final IconData icon;
  final AdjustDirection direction;
  final ValueChanged<AdjustDirection> onDown;
  final VoidCallback onUp;
  final bool enabled;
  final bool parentHeld;
  final bool continuous;
  final bool translucent;
  final double size;

  @override
  State<_PtzButton> createState() => _PtzButtonState();
}

class _PtzButtonState extends State<_PtzButton> {
  bool _localPressed = false;

  static final Color _translucentFill =
      Colors.grey.shade700.withValues(alpha: 0.45);
  static final Color _translucentActive =
      Colors.grey.shade600.withValues(alpha: 0.65);

  void _handleDown(PointerDownEvent _) {
    if (!widget.enabled) return;
    setState(() => _localPressed = true);
    widget.onDown(widget.direction);
  }

  void _handleUp(PointerEvent _) {
    if (!_localPressed && !widget.parentHeld) return;
    setState(() => _localPressed = false);
    widget.onUp();
  }

  @override
  Widget build(BuildContext context) {
    final active = _localPressed || widget.parentHeld;
    final borderColor = widget.continuous
        ? AppColors.accent
        : (active
            ? (widget.translucent ? Colors.white70 : AppColors.textPrimary)
            : (widget.translucent ? Colors.white38 : AppColors.border));

    final Color fill;
    if (widget.translucent) {
      fill = active ? _translucentActive : _translucentFill;
    } else {
      fill = active ? AppColors.surfaceElevated : AppColors.surface;
    }

    final iconColor = widget.translucent
        ? (widget.enabled ? Colors.white : Colors.white54)
        : (widget.enabled ? AppColors.textPrimary : AppColors.textSecondary);

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: widget.enabled ? _handleDown : null,
      onPointerUp: widget.enabled ? _handleUp : null,
      onPointerCancel: widget.enabled ? _handleUp : null,
      child: Material(
        color: fill,
        shape: const CircleBorder(),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: borderColor, width: 1.5),
          ),
          child: Icon(
            widget.icon,
            color: iconColor,
            size: widget.size * 0.44,
          ),
        ),
      ),
    );
  }
}

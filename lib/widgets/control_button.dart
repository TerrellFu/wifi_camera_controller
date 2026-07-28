import 'package:flutter/material.dart';

import '../app/theme.dart';

enum ControlButtonStyle {
  primary,
  secondary,
  danger,
  ghost,
}

class ControlButton extends StatelessWidget {
  const ControlButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.style = ControlButtonStyle.primary,
    this.expanded = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final ControlButtonStyle style;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final colors = _colorsFor(style);
    final child = OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.foreground,
        backgroundColor: colors.background,
        side: BorderSide(color: colors.border),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (expanded) {
      return SizedBox(width: double.infinity, child: child);
    }
    return child;
  }

  _ButtonColors _colorsFor(ControlButtonStyle style) {
    switch (style) {
      case ControlButtonStyle.primary:
        return const _ButtonColors(
          background: AppColors.surfaceElevated,
          foreground: AppColors.textPrimary,
          border: AppColors.border,
        );
      case ControlButtonStyle.secondary:
        return const _ButtonColors(
          background: AppColors.surface,
          foreground: AppColors.textPrimary,
          border: AppColors.border,
        );
      case ControlButtonStyle.danger:
        return const _ButtonColors(
          background: Color(0x33E53935),
          foreground: AppColors.record,
          border: AppColors.record,
        );
      case ControlButtonStyle.ghost:
        return const _ButtonColors(
          background: Colors.transparent,
          foreground: AppColors.textSecondary,
          border: AppColors.border,
        );
    }
  }
}

class _ButtonColors {
  const _ButtonColors({
    required this.background,
    required this.foreground,
    required this.border,
  });

  final Color background;
  final Color foreground;
  final Color border;
}

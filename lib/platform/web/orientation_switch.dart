import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// Web Preview Layer only — Portrait / Landscape chrome toggle.
///
/// This is not an App feature. Mobile builds must not include this control.
class OrientationSwitch extends StatelessWidget {
  const OrientationSwitch({
    super.key,
    required this.isLandscape,
    required this.onChanged,
    this.landscapeAllowed = true,
  });

  final bool isLandscape;
  final bool landscapeAllowed;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFF050607),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Text(
            'Preview:',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(width: 12),
          ChoiceChip(
            label: const Text('Portrait'),
            selected: !isLandscape,
            onSelected: (_) => onChanged(false),
            selectedColor: AppColors.accent,
            labelStyle: TextStyle(
              color: !isLandscape ? Colors.white : AppColors.textSecondary,
            ),
            backgroundColor: AppColors.surface,
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('Landscape'),
            selected: isLandscape,
            // Portrait-only pages: refuse landscape (no flash then snap-back).
            onSelected: landscapeAllowed ? (_) => onChanged(true) : null,
            selectedColor: AppColors.accent,
            labelStyle: TextStyle(
              color: !landscapeAllowed
                  ? AppColors.textSecondary.withValues(alpha: 0.45)
                  : (isLandscape ? Colors.white : AppColors.textSecondary),
            ),
            backgroundColor: AppColors.surface,
          ),
        ],
      ),
    );
  }
}

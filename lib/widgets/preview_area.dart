import 'package:flutter/material.dart';

import '../app/theme.dart';

/// 16:9 preview / video placeholder used across Record / Window / Player.
class PreviewArea extends StatelessWidget {
  const PreviewArea({
    super.key,
    this.label = 'Preview Area',
    this.overlay,
    this.maximized = false,
  });

  final String label;
  final Widget? overlay;
  final bool maximized;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.preview,
        borderRadius: BorderRadius.circular(maximized ? 0 : 12),
        border: maximized ? null : Border.all(color: AppColors.border),
      ),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          children: [
            const Center(
              child: Icon(
                Icons.videocam_outlined,
                color: AppColors.textSecondary,
                size: 42,
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 56),
                child: Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (overlay != null) Positioned.fill(child: overlay!),
          ],
        ),
      ),
    );
  }
}

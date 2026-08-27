import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../models/camera_status.dart';

/// Compact readout strip for Home — Battery + Storage (not a feature button).
class CameraStatusCard extends StatelessWidget {
  const CameraStatusCard({
    super.key,
    required this.status,
  });

  final CameraStatus? status;

  @override
  Widget build(BuildContext context) {
    final offline = status == null;
    final battery = offline ? '—' : status!.batteryLabel;
    final storage = offline ? '—' : status!.storageLabel;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _Metric(
              label: 'BATTERY',
              value: battery,
              icon: Icons.battery_full,
              muted: offline,
            ),
          ),
          Container(
            width: 1,
            height: 36,
            color: AppColors.border.withValues(alpha: 0.8),
          ),
          Expanded(
            child: _Metric(
              label: 'STORAGE',
              value: storage,
              icon: Icons.sd_card_outlined,
              muted: offline,
            ),
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.icon,
    this.muted = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final valueColor =
        muted ? AppColors.textSecondary : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(
                  width: double.infinity,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: valueColor,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

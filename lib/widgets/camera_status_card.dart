import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../models/camera_model.dart';

class CameraStatusCard extends StatelessWidget {
  const CameraStatusCard({
    super.key,
    required this.camera,
  });

  final CameraModel camera;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _StatusCell(
                  label: 'Battery',
                  value: '${camera.battery}%',
                  icon: Icons.battery_full,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatusCell(
                  label: 'Storage',
                  value: camera.storage,
                  icon: Icons.sd_card_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _StatusCell(
                  label: 'WiFi',
                  value: camera.wifiSignal,
                  icon: Icons.wifi,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatusCell(
                  label: 'Temperature',
                  value: '${camera.temperature}°C',
                  icon: Icons.thermostat_outlined,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusCell extends StatelessWidget {
  const _StatusCell({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: AppColors.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}

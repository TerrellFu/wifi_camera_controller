import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../models/camera_status.dart';

/// Status grid for Home. Pass [status] from repository; null → Camera Offline.
class CameraStatusCard extends StatelessWidget {
  const CameraStatusCard({
    super.key,
    required this.status,
    this.wifiSignal = '--',
    this.temperatureLabel = '--',
  });

  final CameraStatus? status;
  final String wifiSignal;
  final String temperatureLabel;

  @override
  Widget build(BuildContext context) {
    final offline = status == null;
    final battery = offline ? 'Camera Offline' : status!.batteryLabel;
    final storage = offline ? 'Camera Offline' : status!.storageLabel;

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
                  value: battery,
                  icon: Icons.battery_full,
                  emphasize: offline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatusCell(
                  label: 'Storage',
                  value: storage,
                  icon: Icons.sd_card_outlined,
                  emphasize: offline,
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
                  value: wifiSignal,
                  icon: Icons.wifi,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatusCell(
                  label: 'Temperature',
                  value: temperatureLabel,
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
    this.emphasize = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool emphasize;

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
                  color:
                      emphasize ? AppColors.disconnected : AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: emphasize ? 13 : 16,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

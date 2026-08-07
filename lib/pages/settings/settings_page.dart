import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../models/setting_model.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  List<SettingModel> _settings = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) LayoutOrientation.ensurePortrait(context);
    });
    _load();
  }

  Future<void> _load() async {
    final settings = await AppDependencies.camera.getSettings();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _loading = false;
    });
  }

  Future<void> _cycleSetting(SettingModel item) async {
    if (item.type == SettingType.readonly || item.options.isEmpty) return;

    final current = item.displayValue;
    final currentIndex = item.options.indexOf(current);
    final nextIndex =
        currentIndex < 0 ? 0 : (currentIndex + 1) % item.options.length;
    final nextValue = item.options[nextIndex];

    await AppDependencies.camera.setSetting(item.key, nextValue);
    final updated = await AppDependencies.camera.getSettings();
    if (!mounted) return;
    setState(() => _settings = updated);
  }

  @override
  Widget build(BuildContext context) {
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (isCurrent && LayoutOrientation.isLandscapeOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          LayoutOrientation.ensurePortrait(context);
        }
      });
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Settings'),
      ),
      // Only settings content scrolls — AppBar stays fixed.
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _settings.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = _settings[index];
                final tappable = item.type != SettingType.readonly &&
                    item.options.isNotEmpty;
                return Material(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: tappable ? () => _cycleSetting(item) : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.name,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Text(
                            item.displayValue,
                            style: const TextStyle(
                              color: AppColors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (tappable) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.chevron_right,
                              color: AppColors.textSecondary,
                              size: 18,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

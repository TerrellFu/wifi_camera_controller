import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../models/setting_model.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const int _perPage = 7;

  List<SettingModel> _settings = const [];
  bool _loading = true;
  bool _busy = false;
  bool _menuEnterStarted = false;
  bool _menuEntered = false;
  bool _exiting = false;
  String? _error;
  int _pageIndex = 0;
  late final PageController _pageController;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) LayoutOrientation.ensurePortrait(context);
    });
    unawaited(_enterAndLoad());
  }

  @override
  void dispose() {
    _pageController.dispose();
    // Enter may finish after a fast Back — still must Menu_Exit.
    if (_menuEntered || _menuEnterStarted) {
      unawaited(() async {
        try {
          await AppDependencies.camera.exitSettings();
        } catch (_) {}
      }());
    }
    super.dispose();
  }

  int get _pageCount {
    if (_settings.isEmpty) return 1;
    return (_settings.length / _perPage).ceil();
  }

  Future<void> _enterAndLoad() async {
    setState(() {
      _loading = true;
      _error = null;
      _pageIndex = 0;
    });
    final swTotal = Stopwatch()..start();
    try {
      // Protocol order: Menu_Enter (wait ACK) → msg_id 2049 list.
      final swEnter = Stopwatch()..start();
      _menuEnterStarted = true;
      await AppDependencies.camera.enterSettings();
      swEnter.stop();
      if (!mounted) {
        // Fast Back during Menu_Enter — exit so camera is not left in menu.
        try {
          await AppDependencies.camera.exitSettings();
        } catch (_) {}
        _menuEnterStarted = false;
        return;
      }
      _menuEntered = true;
      _menuEnterStarted = false;

      final swGet = Stopwatch()..start();
      final settings = await AppDependencies.camera.getSettings();
      swGet.stop();

      if (!mounted) return;
      setState(() {
        _settings = settings;
        _loading = false;
      });
      if (_pageController.hasClients) {
        _pageController.jumpToPage(0);
      }

      swTotal.stop();
      // ignore: avoid_print
      print(
        '[settings] first screen ready: total=${swTotal.elapsedMilliseconds}ms '
        'enter=${swEnter.elapsedMilliseconds}ms '
        'get=${swGet.elapsedMilliseconds}ms '
        'count=${settings.length}',
      );
    } catch (error) {
      swTotal.stop();
      // ignore: avoid_print
      print(
        '[settings] load failed after ${swTotal.elapsedMilliseconds}ms: $error',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _exitAndPop() async {
    if (_exiting) return;
    _exiting = true;
    if (mounted) setState(() => _busy = true);
    try {
      if (_menuEntered || _menuEnterStarted) {
        try {
          await AppDependencies.camera
              .exitSettings()
              .timeout(const Duration(seconds: 5));
        } catch (error) {
          // Still leave the page — do not trap the user on Settings.
          // ignore: avoid_print
          print('Settings Menu_Exit: $error');
        }
        _menuEntered = false;
        _menuEnterStarted = false;
      }
    } finally {
      // Must use pop(), not maybePop(): with PopScope(canPop: false),
      // maybePop() re-invokes onPopInvoked and never removes the route.
      if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _reloadSettings() async {
    final settings = await AppDependencies.camera.getSettings();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _pageIndex = math.min(_pageIndex, math.max(0, _pageCount - 1));
    });
  }

  Future<void> _onTapSetting(SettingModel item) async {
    if (_busy || item.type == SettingType.readonly) return;

    if (item.type == SettingType.text || item.key == 'Device Name') {
      await _editDeviceName(item);
      return;
    }

    await _pickChoice(item);
  }

  Future<void> _pickChoice(SettingModel item) async {
    setState(() => _busy = true);
    List<String> options;
    try {
      options = await AppDependencies.camera.getSettingOptions(item.key);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Load options failed: $error')),
        );
      }
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No options for ${item.name}')),
      );
      return;
    }

    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => _SettingOptionsPage(
          title: item.name,
          currentValue: item.displayValue,
          options: options,
        ),
      ),
    );

    if (selected == null || selected == item.displayValue || !mounted) return;
    await _applySetting(item.key, selected);
  }

  Future<void> _editDeviceName(SettingModel item) async {
    final next = await showDialog<String>(
      context: context,
      builder: (context) => _DeviceNameDialog(initialValue: item.displayValue),
    );
    if (next == null || next.isEmpty || next == item.displayValue || !mounted) {
      return;
    }
    await _applySetting(item.key, next);
  }

  Future<void> _applySetting(String key, String value) async {
    setState(() => _busy = true);
    try {
      await AppDependencies.camera.setSetting(key, value);
      await _reloadSettings();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Set $key failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildSettingTile(SettingModel item) {
    final tappable = item.type != SettingType.readonly;
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: tappable && !_busy
            ? () => unawaited(_onTapSetting(item))
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: Text(
                        item.displayValue,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                color: tappable
                    ? AppColors.textSecondary
                    : AppColors.textSecondary.withValues(alpha: 0.35),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPage(int page) {
    final start = page * _perPage;
    final end = math.min(start + _perPage, _settings.length);
    final slice = _settings.sublist(start, end);
    // Always 7 equal slots; trailing slots stay empty when the page is short.
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
      child: Column(
        children: [
          for (var slot = 0; slot < _perPage; slot++) ...[
            if (slot > 0 && slot < slice.length)
              const Divider(height: 1, thickness: 1, color: AppColors.border),
            Expanded(
              child: slot < slice.length
                  ? _buildSettingTile(slice[slot])
                  : const SizedBox.expand(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPager() {
    if (_pageCount <= 1) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Row(
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: _pageIndex > 0 && !_busy
                ? () => _pageController.previousPage(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                    )
                : null,
            icon: const Icon(Icons.chevron_left),
            color: AppColors.textPrimary,
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_pageCount, (i) {
                final active = i == _pageIndex;
                return Container(
                  width: active ? 16 : 8,
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: active ? AppColors.accent : AppColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                );
              }),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: _pageIndex < _pageCount - 1 && !_busy
                ? () => _pageController.nextPage(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                    )
                : null,
            icon: const Icon(Icons.chevron_right),
            color: AppColors.textPrimary,
          ),
        ],
      ),
    );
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_exitAndPop());
      },
      child: Scaffold(
        key: AppKeys.settingsPage,
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          title: const Text('Settings'),
          leading: IconButton(
            key: AppKeys.settingsBack,
            icon: const Icon(Icons.arrow_back),
            onPressed: _exiting ? null : () => unawaited(_exitAndPop()),
          ),
        ),
        body: Stack(
          children: [
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => unawaited(_enterAndLoad()),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else
              Column(
                children: [
                  Expanded(
                    child: PageView.builder(
                      controller: _pageController,
                      itemCount: _pageCount,
                      onPageChanged: (i) => setState(() => _pageIndex = i),
                      itemBuilder: (context, page) => _buildPage(page),
                    ),
                  ),
                  _buildPager(),
                ],
              ),
            if (_busy && !_loading)
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      ),
    );
  }
}

/// Option picker: tap selects locally; Back confirms; Close cancels (no change).
class _SettingOptionsPage extends StatefulWidget {
  const _SettingOptionsPage({
    required this.title,
    required this.currentValue,
    required this.options,
  });

  final String title;
  final String currentValue;
  final List<String> options;

  @override
  State<_SettingOptionsPage> createState() => _SettingOptionsPageState();
}

class _SettingOptionsPageState extends State<_SettingOptionsPage> {
  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.currentValue;
  }

  void _confirm() => Navigator.pop(context, _selected);

  void _cancel() => Navigator.pop(context);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _confirm();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          automaticallyImplyLeading: false,
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _confirm,
          ),
          title: Text(widget.title),
          actions: [
            IconButton(
              tooltip: 'Cancel',
              icon: const Icon(Icons.close),
              onPressed: _cancel,
            ),
          ],
        ),
        body: ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: widget.options.length,
          separatorBuilder: (_, _) => const Divider(
            height: 1,
            color: AppColors.border,
          ),
          itemBuilder: (context, index) {
            final option = widget.options[index];
            final isSelected = option == _selected;
            return Material(
              color: AppColors.surface,
              child: InkWell(
                onTap: () => setState(() => _selected = option),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isSelected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: isSelected
                            ? AppColors.accent
                            : AppColors.textSecondary,
                        size: 22,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          option,
                          style: TextStyle(
                            color: isSelected
                                ? AppColors.accent
                                : AppColors.textPrimary,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Owns [TextEditingController] so it is not disposed while the dialog
/// route is still animating out (avoids red-screen on Cancel/Save).
class _DeviceNameDialog extends StatefulWidget {
  const _DeviceNameDialog({required this.initialValue});

  final String initialValue;

  @override
  State<_DeviceNameDialog> createState() => _DeviceNameDialogState();
}

class _DeviceNameDialogState extends State<_DeviceNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text(
        'Device Name',
        style: TextStyle(color: AppColors.textPrimary),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 32,
        style: const TextStyle(color: AppColors.textPrimary),
        decoration: const InputDecoration(
          hintText: 'Wi-Fi name',
          hintStyle: TextStyle(color: AppColors.textSecondary),
          counterStyle: TextStyle(color: AppColors.textSecondary),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.border),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: AppColors.accent),
          ),
        ),
        onSubmitted: (value) => Navigator.pop(context, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

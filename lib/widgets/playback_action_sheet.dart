import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../models/video_model.dart';

/// Result of [showPlaybackActionSheet].
enum PlaybackSheetAction {
  saveToPhotos,
  share,
  airPlay,
  viewDetails,
  delete,
  cancel,
}

/// Portrait player action sheet — dimmed full-screen barrier, menu in bottom half.
Future<PlaybackSheetAction?> showPlaybackActionSheet(BuildContext context) {
  return showGeneralDialog<PlaybackSheetAction>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.72),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (context, animation, secondaryAnimation) {
      return const SizedBox.shrink();
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return Stack(
        children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: const _PlaybackActionMenu(),
            ),
          ),
        ],
      );
    },
  );
}

Future<void> showPlaybackVideoDetails(
  BuildContext context, {
  required VideoFile video,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      return AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Details',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow('Name', video.name),
              _detailRow('Resolution', video.resolutionLabel),
              _detailRow('Duration', video.durationLabel),
              _detailRow(
                'Size',
                video.size > 0
                    ? '${(video.size / (1024 * 1024)).toStringAsFixed(1)} MB'
                    : '—',
              ),
              _detailRow('Path', _displayRemotePath(video.remotePath)),
              _detailRow('Date', video.date),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}

/// Confirm destructive delete. Returns true when user confirms.
Future<bool> confirmPlaybackDelete(
  BuildContext context, {
  VideoFile? video,
  int count = 1,
}) async {
  final n = video != null ? 1 : count.clamp(1, 1 << 20);
  final title = n == 1 ? 'Delete Video?' : 'Delete $n Videos?';
  final body = video != null
      ? 'Delete "${video.name}" from the camera? This cannot be undone.'
      : 'Delete $n videos from the camera? This cannot be undone.';

  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      final size = MediaQuery.sizeOf(context);
      final isLandscape = size.width > size.height;
      return AlertDialog(
        backgroundColor: AppColors.surface,
        insetPadding: EdgeInsets.symmetric(
          horizontal: isLandscape ? size.width * 0.28 : 40,
          vertical: 24,
        ),
        title: Text(
          title,
          style: const TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          body,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        actions: [
          SizedBox(
            width: double.maxFinite,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Cancel',
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Delete',
                      child: TextButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.record,
                        ),
                        child: const Text('Delete'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// Bottom sheet: Save to Photos / Cancel (list bulk download).
Future<bool> showSaveToPhotosSheet(BuildContext context) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AppColors.surfaceElevated,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) {
      final bottom = MediaQuery.paddingOf(context).bottom;
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 10, 8, 8 + bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                title: const Text(
                  'Save to Photos',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                trailing: const Icon(
                  Icons.photo_library_outlined,
                  color: AppColors.textPrimary,
                ),
                onTap: () => Navigator.of(context).pop(true),
              ),
              ListTile(
                title: const Text(
                  'Cancel',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                trailing: const Icon(Icons.close, color: AppColors.textPrimary),
                onTap: () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      );
    },
  );
  return result == true;
}

/// Strip camera mount prefix so Path shows e.g. `/DCIM/...` not `/tmp/SD0/DCIM/...`.
String _displayRemotePath(String remotePath) {
  const prefix = '/tmp/SD0';
  if (remotePath.startsWith(prefix)) {
    final rest = remotePath.substring(prefix.length);
    return rest.isEmpty ? '/' : rest;
  }
  return remotePath;
}

Widget _detailRow(String label, String value) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value.isEmpty ? '—' : value,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 14,
          ),
        ),
      ],
    ),
  );
}

class _PlaybackActionMenu extends StatelessWidget {
  const _PlaybackActionMenu();

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final screenW = MediaQuery.sizeOf(context).width;
    final menuW = (screenW * 0.88).clamp(280.0, 420.0);

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 10 + bottom),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: menuW,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _item(
                        label: 'Save to Photos',
                        icon: Icons.photo_library_outlined,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.saveToPhotos),
                      ),
                      _item(
                        label: 'Share',
                        icon: Icons.ios_share,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.share),
                      ),
                      _item(
                        label: 'AirPlay',
                        icon: Icons.airplay,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.airPlay),
                      ),
                      _item(
                        label: 'View Details',
                        icon: Icons.info_outline,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.viewDetails),
                      ),
                      _item(
                        label: 'Delete',
                        icon: Icons.delete_outline,
                        destructive: true,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.delete),
                      ),
                      const Divider(color: AppColors.border, height: 16),
                      _item(
                        label: 'Cancel',
                        icon: Icons.close,
                        onTap: () => Navigator.of(context)
                            .pop(PlaybackSheetAction.cancel),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _item({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    final color = destructive ? AppColors.record : AppColors.textPrimary;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      title: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
      trailing: Icon(icon, color: color, size: 22),
    );
  }
}

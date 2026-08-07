import '../models/video_model.dart';

/// Prototype video list until Camera-X1 file-list protocol is wired.
///
/// Used by [MockCameraService] and [BridgeCameraService] so Chrome Phone Shell
/// (Bridge path) still shows the Playback UI.
class MockVideoCatalog {
  MockVideoCatalog._();

  static const List<VideoFolder> folders = [
    VideoFolder(
      date: '2026-07-28',
      videos: [
        VideoFile(
          id: 'vid-001',
          name: 'VID001',
          duration: Duration(seconds: 12),
          resolution: '4K',
          frameRate: '60FPS',
          size: 48000000,
          remotePath: '/DCIM/2026-07-28/VID001.MP4',
          thumbnail: 'placeholder_1',
          downloaded: false,
          date: '2026-07-28',
        ),
        VideoFile(
          id: 'vid-002',
          name: 'VID002',
          duration: Duration(minutes: 1, seconds: 42),
          resolution: '4K',
          frameRate: '60FPS',
          size: 210000000,
          remotePath: '/DCIM/2026-07-28/VID002.MP4',
          thumbnail: 'placeholder_2',
          downloaded: false,
          date: '2026-07-28',
        ),
        VideoFile(
          id: 'vid-003',
          name: 'VID003',
          duration: Duration(minutes: 3, seconds: 8),
          resolution: '4K',
          frameRate: '30FPS',
          size: 320000000,
          remotePath: '/DCIM/2026-07-28/VID003.MP4',
          thumbnail: 'placeholder_3',
          downloaded: false,
          date: '2026-07-28',
        ),
      ],
    ),
    VideoFolder(
      date: '2026-07-27',
      videos: [
        VideoFile(
          id: 'vid-004',
          name: 'VID004',
          duration: Duration(seconds: 58),
          resolution: '1080P',
          frameRate: '60FPS',
          size: 90000000,
          remotePath: '/DCIM/2026-07-27/VID004.MP4',
          thumbnail: 'placeholder_4',
          downloaded: false,
          date: '2026-07-27',
        ),
        VideoFile(
          id: 'vid-005',
          name: 'VID005',
          duration: Duration(minutes: 4, seconds: 21),
          resolution: '4K',
          frameRate: '60FPS',
          size: 510000000,
          remotePath: '/DCIM/2026-07-27/VID005.MP4',
          thumbnail: 'placeholder_5',
          downloaded: false,
          date: '2026-07-27',
        ),
      ],
    ),
  ];
}

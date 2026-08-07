import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/theme.dart';
import '../../events/camera_event.dart';
import '../../services/mock_camera_event_service.dart';
import '../../state/camera_event_manager.dart';
import '../../widgets/page_scroll.dart';

/// Chrome test entry — inject Mock events and list [CameraEvent]s.
class EventMockPage extends StatefulWidget {
  const EventMockPage({super.key});

  @override
  State<EventMockPage> createState() => _EventMockPageState();
}

class _EventMockPageState extends State<EventMockPage> {
  late final CameraEventManager _manager;
  MockCameraEventService? _mock;

  @override
  void initState() {
    super.initState();
    _manager = AppDependencies.cameraEventManager;
    final service = AppDependencies.cameraEventService;
    if (service is MockCameraEventService) {
      _mock = service;
    }
    _manager.addListener(_onChanged);
  }

  @override
  void dispose() {
    _manager.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _emitStarting() {
    final mock = _mock;
    if (mock != null) {
      mock.emitRecordStarting();
      return;
    }
    _manager.handleMessage({
      'msg_id': 7,
      'type': 'starting_video_record',
    });
  }

  void _emitComplete() {
    final mock = _mock;
    if (mock != null) {
      mock.emitRecordComplete();
      return;
    }
    _manager.handleMessage({
      'msg_id': 7,
      'type': 'video_record_complete',
      'param': r'C:\VIDEOS\07-31-2026\SHOT0001.MP4',
    });
  }

  @override
  Widget build(BuildContext context) {
    final events = _manager.recentEvents;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Camera Events'),
      ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Mock notifications (no Camera command)',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _emitStarting,
                        child: const Text('Record Starting'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _emitComplete,
                        child: const Text('Record Complete'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Events (${events.length})',
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.preview,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: events.isEmpty
                        ? const Center(
                            child: Text(
                              'No events yet',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: events.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 16),
                            itemBuilder: (context, index) {
                              return _EventTile(event: events[index]);
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event});

  final CameraEvent event;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          event.type.name,
          style: const TextStyle(
            color: AppColors.accent,
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'msgId=${event.msgId}  raw=${event.rawType}',
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
          ),
        ),
        if (event.param != null) ...[
          const SizedBox(height: 4),
          Text(
            'param=${event.param}',
            style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 12,
            ),
          ),
        ],
      ],
    );
  }
}

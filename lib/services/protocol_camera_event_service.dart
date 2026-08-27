import 'dart:async';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../events/camera_event.dart';
import '../events/camera_event_parser.dart';
import 'camera_event_service.dart';

/// Forwards [CameraTcpClient.notifications] into [CameraEvent]s (no HTTP/SSE).
///
/// Used on Android / desktop where the app owns the TCP session directly.
class ProtocolCameraEventService implements CameraEventService {
  ProtocolCameraEventService(this._tcp);

  final CameraTcpClient _tcp;

  final StreamController<CameraEvent> _controller =
      StreamController<CameraEvent>.broadcast();

  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _running = false;

  @override
  Stream<CameraEvent> get events => _controller.stream;

  @override
  Future<void> start() async {
    if (_running) return;
    _running = true;
    _sub = _tcp.notifications.listen(
      _onNotification,
      onError: (Object error) {
        // ignore: avoid_print
        print('Protocol TCP notifications error: $error');
      },
    );
    // ignore: avoid_print
    print('Protocol camera events listening on TCP notifications');
  }

  @override
  Future<void> stop() async {
    _running = false;
    await _sub?.cancel();
    _sub = null;
  }

  void _onNotification(Map<String, dynamic> raw) {
    final event = CameraEventParser.tryParse(raw);
    if (event == null || _controller.isClosed) return;
    // ignore: avoid_print
    print(
      'Protocol TCP event: ${event.type.name}/${event.rawType}'
      '${event.param != null ? ' param=${event.param}' : ''}',
    );
    _controller.add(event);
  }

  @override
  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}

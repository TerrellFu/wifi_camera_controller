import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../events/camera_event.dart';
import '../events/camera_event_parser.dart';
import 'camera_event_service.dart';
import 'sse_event_stream.dart';

/// Listens to Camera Bridge `GET /events` (Server-Sent Events).
///
/// On Chrome / Flutter web, uses browser EventSource.
/// Bridge SSE must use socket hijack (see camera_bridge_server) so body
/// chunks actually reach clients.
class BridgeCameraEventService implements CameraEventService {
  BridgeCameraEventService({
    this.baseUrl = 'http://127.0.0.1:8080',
  });

  final String baseUrl;

  final StreamController<CameraEvent> _controller =
      StreamController<CameraEvent>.broadcast();

  StreamSubscription<String>? _sub;
  bool _running = false;
  int _failStreak = 0;

  @override
  Stream<CameraEvent> get events => _controller.stream;

  @override
  Future<void> start() async {
    if (_running) return;
    _running = true;
    unawaited(_listenLoop());
  }

  @override
  Future<void> stop() async {
    _running = false;
    await _sub?.cancel();
    _sub = null;
  }

  Future<void> _listenLoop() async {
    while (_running) {
      try {
        await _openSse();
        _failStreak = 0;
      } catch (error) {
        _failStreak += 1;
        if (_failStreak <= 3 || _failStreak % 10 == 0) {
          // ignore: avoid_print
          print('Bridge SSE reconnect (#$_failStreak): $error');
        }
      }
      if (!_running) break;
      final delaySec = math.min(30, 2 * (1 << math.min(_failStreak, 4)));
      await Future<void>.delayed(Duration(seconds: delaySec));
    }
  }

  Future<void> _openSse() async {
    final done = Completer<void>();
    if (_failStreak == 0) {
      // ignore: avoid_print
      print('Bridge SSE connecting $baseUrl/events');
    }
    _sub = openSseDataStream('$baseUrl/events').listen(
      (payload) {
        _failStreak = 0;
        _onPayload(payload);
      },
      onError: (Object error) {
        if (_failStreak < 3) {
          // ignore: avoid_print
          print('Bridge SSE error: $error');
        }
        if (!done.isCompleted) done.completeError(error);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    try {
      await done.future;
    } finally {
      await _sub?.cancel();
      _sub = null;
    }
  }

  void _onPayload(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;
      // Ignore SSE ready handshake.
      if (decoded['listening'] == true) return;
      final event = CameraEventParser.tryParse(decoded);
      if (event == null || _controller.isClosed) return;
      // ignore: avoid_print
      print(
        'Bridge SSE event: ${event.type.name}/${event.rawType}'
        '${event.param != null ? ' param=${event.param}' : ''}',
      );
      _controller.add(event);
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}

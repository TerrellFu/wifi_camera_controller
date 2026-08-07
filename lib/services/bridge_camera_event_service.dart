import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../events/camera_event.dart';
import '../events/camera_event_parser.dart';
import 'camera_event_service.dart';

/// Listens to Camera Bridge `GET /events` (Server-Sent Events).
class BridgeCameraEventService implements CameraEventService {
  BridgeCameraEventService({
    this.baseUrl = 'http://127.0.0.1:8080',
  });

  final String baseUrl;

  final StreamController<CameraEvent> _controller =
      StreamController<CameraEvent>.broadcast();

  StreamSubscription<String>? _lineSub;
  http.Client? _streamClient;
  bool _running = false;
  String _sseBuffer = '';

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
    await _lineSub?.cancel();
    _lineSub = null;
    _streamClient?.close();
    _streamClient = null;
    _sseBuffer = '';
  }

  Future<void> _listenLoop() async {
    while (_running) {
      try {
        await _openSse();
      } catch (_) {
        // Bridge may be down — retry.
      }
      if (!_running) break;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
  }

  Future<void> _openSse() async {
    final client = http.Client();
    _streamClient = client;
    final request = http.Request('GET', Uri.parse('$baseUrl/events'));
    request.headers['Accept'] = 'text/event-stream';

    final response = await client.send(request).timeout(
      const Duration(seconds: 10),
    );
    if (response.statusCode != 200) {
      client.close();
      throw StateError('SSE /events HTTP ${response.statusCode}');
    }

    final done = Completer<void>();
    _lineSub = response.stream
        .transform(utf8.decoder)
        .listen(
      _onChunk,
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    await _lineSub?.cancel();
    _lineSub = null;
    client.close();
    if (identical(_streamClient, client)) {
      _streamClient = null;
    }
  }

  void _onChunk(String chunk) {
    _sseBuffer += chunk;
    while (true) {
      final sep = _sseBuffer.indexOf('\n\n');
      if (sep < 0) break;
      final frame = _sseBuffer.substring(0, sep);
      _sseBuffer = _sseBuffer.substring(sep + 2);
      _handleFrame(frame);
    }
  }

  void _handleFrame(String frame) {
    for (final line in frame.split('\n')) {
      final trimmed = line.trimRight();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trimLeft();
      if (payload.isEmpty || payload.startsWith(':')) continue;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          final event = CameraEventParser.tryParse(decoded);
          if (event != null && !_controller.isClosed) {
            _controller.add(event);
          }
        }
      } catch (_) {}
    }
  }

  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}

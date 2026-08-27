import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../events/camera_event.dart';
import '../events/camera_event_parser.dart';
import '../services/camera_event_service.dart';

typedef CameraEventHook = void Function(CameraEvent event);

/// Receives, parses, and fans out Camera async notifications.
///
/// Does not talk to Features — only receive / parse / dispatch.
class CameraEventManager extends ChangeNotifier {
  CameraEventManager({this._service}) {
    final source = _service;
    if (source != null) {
      _subscription = source.events.listen(_emit);
    }
  }

  final CameraEventService? _service;
  final StreamController<CameraEvent> _controller =
      StreamController<CameraEvent>.broadcast();
  final ListQueue<CameraEvent> _recent = ListQueue<CameraEvent>();
  final List<CameraEventHook> _hooks = <CameraEventHook>[];
  StreamSubscription<CameraEvent>? _subscription;

  static const int maxRecent = 50;

  CameraEvent? _lastEvent;

  CameraEvent? get lastEvent => _lastEvent;

  /// Newest-first snapshot for UI.
  List<CameraEvent> get recentEvents => List<CameraEvent>.unmodifiable(_recent);

  Stream<CameraEvent> get events => _controller.stream;

  /// Synchronous listener (e.g. battery UI). Returns an unregister callback.
  VoidCallback addHook(CameraEventHook hook) {
    _hooks.add(hook);
    return () => _hooks.remove(hook);
  }

  /// Ingest a raw camera/Bridge JSON map (notification only).
  void handleMessage(Map<dynamic, dynamic> json) {
    final event = CameraEventParser.tryParse(json);
    if (event != null) _emit(event);
  }

  void _emit(CameraEvent event) {
    _lastEvent = event;
    _recent.addFirst(event);
    while (_recent.length > maxRecent) {
      _recent.removeLast();
    }
    for (final hook in List<CameraEventHook>.from(_hooks)) {
      try {
        hook(event);
      } catch (error) {
        // ignore: avoid_print
        print('CameraEventManager hook error: $error');
      }
    }
    if (!_controller.isClosed) {
      _controller.add(event);
    }
    notifyListeners();
  }

  Future<void> start() async {
    await _service?.start();
  }

  Future<void> stop() async {
    await _service?.stop();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    _hooks.clear();
    _controller.close();
    super.dispose();
  }
}

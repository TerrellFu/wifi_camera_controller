import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web: browser [EventSource] for live SSE chunks.
///
/// Retain `.toJS` wrappers so listeners are not GC'd.
/// Bridge must flush SSE via `Request.hijack` (StreamController body was a
/// no-op on the wire).
Stream<String> openSseDataStream(String url) {
  web.EventSource? source;
  final retained = <JSFunction>[];

  late final StreamController<String> controller;
  controller = StreamController<String>(
    onListen: () {
      if (source != null) return;
      // ignore: avoid_print
      print('EventSource open $url');
      final es = web.EventSource(url);
      source = es;

      void push(String payload) {
        if (payload.isEmpty || controller.isClosed) return;
        Timer.run(() {
          if (!controller.isClosed) controller.add(payload);
        });
      }

      final onMessage = (web.MessageEvent event) {
        final payload = _messageDataToString(event.data);
        if (payload != null) push(payload);
      }.toJS;
      retained.add(onMessage);
      es.onmessage = onMessage;

      final onReady = (web.Event event) {
        final message = event as web.MessageEvent;
        final payload = _messageDataToString(message.data);
        if (payload != null) push(payload);
      }.toJS;
      retained.add(onReady);
      es.addEventListener('ready', onReady);

      final onError = (web.Event _) {
        // Transient errors: EventSource reconnects itself (CONNECTING).
        // Only fail the Dart stream when the browser gives up (CLOSED).
        if (es.readyState == web.EventSource.CLOSED) {
          // ignore: avoid_print
          print('EventSource CLOSED');
          if (!controller.isClosed) {
            controller.addError(StateError('EventSource closed'));
            unawaited(controller.close());
          }
        }
      }.toJS;
      retained.add(onError);
      es.onerror = onError;
    },
    onCancel: () {
      source?.close();
      source = null;
      retained.clear();
    },
  );

  return controller.stream;
}

String? _messageDataToString(JSAny? data) {
  if (data == null) return null;
  final dartified = data.dartify();
  if (dartified is String) return dartified;
  return dartified?.toString();
}

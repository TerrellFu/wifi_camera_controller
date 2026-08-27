import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// IO / VM: stream SSE via `package:http` (supports chunked responses).
Stream<String> openSseDataStream(String url) {
  final controller = StreamController<String>();
  http.Client? client;
  StreamSubscription<List<int>>? sub;
  var buffer = '';

  Future<void> run() async {
    client = http.Client();
    final request = http.Request('GET', Uri.parse(url));
    request.headers['Accept'] = 'text/event-stream';
    request.headers['Cache-Control'] = 'no-cache';
    final response = await client!.send(request);
    if (response.statusCode != 200) {
      throw StateError('SSE HTTP ${response.statusCode}');
    }
    sub = response.stream.listen(
      (chunk) {
        buffer += utf8.decode(chunk);
        while (true) {
          final sep = buffer.indexOf('\n\n');
          if (sep < 0) break;
          final frame = buffer.substring(0, sep);
          buffer = buffer.substring(sep + 2);
          for (final line in frame.split('\n')) {
            final trimmed = line.trimRight();
            if (!trimmed.startsWith('data:')) continue;
            final payload = trimmed.substring(5).trimLeft();
            if (payload.isEmpty || payload.startsWith(':')) continue;
            if (!controller.isClosed) controller.add(payload);
          }
        }
      },
      onError: controller.addError,
      onDone: () {
        if (!controller.isClosed) controller.close();
      },
      cancelOnError: true,
    );
  }

  controller.onListen = () {
    unawaited(run().catchError((Object e, StackTrace st) {
      if (!controller.isClosed) {
        controller.addError(e, st);
        controller.close();
      }
    }));
  };

  controller.onCancel = () async {
    await sub?.cancel();
    client?.close();
  };

  return controller.stream;
}

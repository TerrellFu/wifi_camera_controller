import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Prove Bridge notify → SSE for record (and other) event types.
///
///   dart run bin/sse_probe.dart
///   dart run bin/sse_probe.dart starting_video_record
///   dart run bin/sse_probe.dart video_record_complete
Future<void> main(List<String> args) async {
  final base = Platform.environment['BRIDGE_URL'] ?? 'http://127.0.0.1:8080';
  final type = args.isNotEmpty ? args.first : 'starting_video_record';
  final eventsUri = Uri.parse('$base/events');
  final notifyUri = Uri.parse('$base/debug/notify');

  print('=== SSE hop probe ===');
  print('expect type=$type');

  final received = <String>[];
  final ready = Completer<void>();
  final gotTarget = Completer<String>();
  final client = HttpClient();

  try {
    final req = await client.getUrl(eventsUri);
    req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
    final resp = await req.close().timeout(const Duration(seconds: 5));
    print('HTTP ${resp.statusCode}');
    if (resp.statusCode != 200) {
      exitCode = 2;
      return;
    }

    var buffer = '';
    late final StreamSubscription<List<int>> sub;
    sub = resp.listen((chunk) {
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
          if (payload.isEmpty) continue;
          print('RECV data: $payload');
          received.add(payload);
          if (payload.contains('"listening"') && !ready.isCompleted) {
            ready.complete();
          }
          if (payload.contains('"type":"$type"') && !gotTarget.isCompleted) {
            gotTarget.complete(payload);
          }
        }
      }
    });

    await ready.future.timeout(const Duration(seconds: 5));
    print('hop1 OK: SSE ready');

    final injectBody = jsonEncode({
      'msg_id': 7,
      'type': type,
      'param': type == 'video_record_complete' ? '/tmp/probe.mp4' : '',
    });
    print('POST /debug/notify $injectBody');
    final post = await client.postUrl(notifyUri);
    post.headers.contentType = ContentType.json;
    post.write(injectBody);
    final postResp = await post.close().timeout(const Duration(seconds: 5));
    final postText = await postResp.transform(utf8.decoder).join();
    print('inject HTTP ${postResp.statusCode} $postText');

    final payload = await gotTarget.future.timeout(const Duration(seconds: 5));
    print('hop2 OK: SSE delivered $type');
    print('payload=$payload');
    print('=== RESULT: SSE path WORKS for $type (HTTP event relay not required for delivery) ===');
    await sub.cancel();
    exitCode = 0;
  } on TimeoutException catch (e) {
    stderr.writeln('FAIL timeout: $e');
    stderr.writeln('received (${received.length}): $received');
    print('=== RESULT: SSE path BROKEN for $type ===');
    exitCode = 1;
  } catch (e, st) {
    stderr.writeln('FAIL: $e\n$st');
    exitCode = 1;
  } finally {
    client.close(force: true);
  }
}

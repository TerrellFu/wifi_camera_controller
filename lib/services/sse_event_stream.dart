import 'sse_event_stream_io.dart'
    if (dart.library.js_interop) 'sse_event_stream_web.dart' as impl;

/// Opens a stream of SSE `data:` payloads from [url].
///
/// On Flutter web, uses browser [EventSource] (XHR-based `package:http`
/// buffers the whole response and never delivers live notification chunks).
Stream<String> openSseDataStream(String url) => impl.openSseDataStream(url);

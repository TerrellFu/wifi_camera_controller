import 'dart:convert';
import 'dart:typed_data';

/// Loopback rewrite of Camera-X1 RTSP URLs, plus a small client filter.
///
/// Camera-X1 dies on SETUP-replay / TCP RST, not on GET_PARAMETER itself.
/// Swallowing keepalives made the encoder pause until the player reconnected
/// (periodic freeze, then recover). Forward GET_PARAMETER; still drop client
/// RTCP RR (ffmpeg/mpv) which X1 does not handle on interleaved TCP.
class RtspOrigins {
  const RtspOrigins({required this.camera, required this.local});

  /// e.g. `rtsp://192.168.42.1` (no trailing slash)
  final String camera;

  /// e.g. `rtsp://127.0.0.1:8554`
  final String local;

  String get cameraHost {
    final uri = Uri.parse(camera);
    return uri.host;
  }
}

class RtspFrame {
  RtspFrame.interleaved({required this.channel, required this.payload})
      : interleaved = true,
        startLine = null,
        headers = const {},
        body = Uint8List(0);

  RtspFrame.message({
    required this.startLine,
    required this.headers,
    required this.body,
  })  : interleaved = false,
        channel = 0,
        payload = Uint8List(0);

  final bool interleaved;
  final int channel;
  final Uint8List payload;
  final String? startLine;
  final Map<String, String> headers;
  final Uint8List body;

  bool get isRequest {
    final line = startLine;
    if (line == null) return false;
    return !line.startsWith('RTSP/');
  }

  String? get method {
    if (!isRequest) return null;
    final line = startLine;
    if (line == null) return null;
    final space = line.indexOf(' ');
    if (space <= 0) return null;
    return line.substring(0, space).toUpperCase();
  }

  String? header(String name) => headers[name.toLowerCase()];
}

enum RtspClientAction { forward, drop }

class RtspSanitizePolicy {
  var playSeen = false;
  var rtpSeen = false;

  bool get spliceCameraToClient => rtpSeen;

  RtspClientAction onClientFrame(RtspFrame frame) {
    if (frame.method == 'PLAY') playSeen = true;
    if (frame.interleaved) return RtspClientAction.drop;
    // GET_PARAMETER must reach the camera. A local 200 kept MediaMTX happy
    // while X1's RTSP session timed out → RTP pause → freeze → reconnect.
    return RtspClientAction.forward;
  }

  void onCameraFrame(RtspFrame frame) {
    if (frame.interleaved) rtpSeen = true;
    if (frame.startLine != null &&
        frame.startLine!.startsWith('RTSP/1.0 200') &&
        playSeen) {
      rtpSeen = true;
    }
  }
}

/// RTSP TEARDOWN before closing the camera TCP — hard RST freezes Camera-X1.
String buildRtspTeardown({
  required String controlUrl,
  required int cSeq,
  required String sessionId,
}) {
  return 'TEARDOWN $controlUrl RTSP/1.0\r\n'
      'CSeq: $cSeq\r\n'
      'Session: $sessionId\r\n\r\n';
}

/// Try to take one RTSP frame from [buffer]. Returns bytes consumed, or 0.
({int consumed, RtspFrame? frame}) consumeRtspFrame(List<int> buffer) {
  if (buffer.isEmpty) return (consumed: 0, frame: null);

  if (buffer[0] == 0x24) {
    if (buffer.length < 4) return (consumed: 0, frame: null);
    final channel = buffer[1];
    final length = (buffer[2] << 8) | buffer[3];
    final total = 4 + length;
    if (buffer.length < total) return (consumed: 0, frame: null);
    return (
      consumed: total,
      frame: RtspFrame.interleaved(
        channel: channel,
        payload: Uint8List.fromList(buffer.sublist(4, total)),
      ),
    );
  }

  final headerEnd = _indexOfCrlfCrlf(buffer);
  if (headerEnd < 0) return (consumed: 0, frame: null);
  final headerBytes = buffer.sublist(0, headerEnd);
  final headerText = utf8.decode(headerBytes, allowMalformed: true);
  final parsed = _parseHeaders(headerText);
  final contentLength = int.tryParse(parsed.headers['content-length'] ?? '') ?? 0;
  final total = headerEnd + 4 + contentLength;
  if (buffer.length < total) return (consumed: 0, frame: null);
  return (
    consumed: total,
    frame: RtspFrame.message(
      startLine: parsed.startLine,
      headers: parsed.headers,
      body: Uint8List.fromList(buffer.sublist(headerEnd + 4, total)),
    ),
  );
}

Uint8List encodeInterleaved({required int channel, required Uint8List payload}) {
  final out = Uint8List(4 + payload.length);
  out[0] = 0x24;
  out[1] = channel & 0xff;
  out[2] = (payload.length >> 8) & 0xff;
  out[3] = payload.length & 0xff;
  out.setRange(4, out.length, payload);
  return out;
}

Uint8List encodeRtspMessage(RtspFrame frame, RtspOrigins origins, {required bool toCamera}) {
  var start = frame.startLine ?? '';
  start = rewriteOrigins(start, origins, toCamera: toCamera);

  final rewrittenHeaders = <String, String>{};
  for (final entry in frame.headers.entries) {
    if (entry.key == 'content-length') continue;
    rewrittenHeaders[entry.key] = rewriteOrigins(
      entry.value,
      origins,
      toCamera: toCamera,
    );
  }

  var body = frame.body;
  if (body.isNotEmpty) {
    final text = utf8.decode(body, allowMalformed: true);
    final rewritten = rewriteOrigins(text, origins, toCamera: toCamera);
    body = Uint8List.fromList(utf8.encode(rewritten));
  }
  if (body.isNotEmpty) {
    rewrittenHeaders['content-length'] = '${body.length}';
  }

  final lines = <String>[start];
  rewrittenHeaders.forEach((key, value) {
    lines.add('${_headerName(key)}: $value');
  });
  final head = '${lines.join('\r\n')}\r\n\r\n';
  final headBytes = utf8.encode(head);
  final out = Uint8List(headBytes.length + body.length);
  out.setRange(0, headBytes.length, headBytes);
  if (body.isNotEmpty) {
    out.setRange(headBytes.length, out.length, body);
  }
  return out;
}

String rewriteOrigins(String text, RtspOrigins origins, {required bool toCamera}) {
  if (toCamera) {
    return text
        .replaceAll(origins.local, origins.camera)
        .replaceAll('IN IP4 127.0.0.1', 'IN IP4 ${origins.cameraHost}');
  }
  final host = origins.cameraHost;
  // Longer :554 form first — otherwise rtsp://host:554 becomes rtsp://local:554.
  return text
      .replaceAll('rtsp://$host:554', origins.local)
      .replaceAll('rtsp://$host', origins.local)
      .replaceAll('IN IP4 $host', 'IN IP4 127.0.0.1');
}

/// Keep header order / unknown fields. Only rewrite camera↔loopback URLs.
Uint8List rewriteRawRtspMessage(
  Uint8List raw,
  RtspOrigins origins, {
  required bool toCamera,
}) {
  final text = utf8.decode(raw, allowMalformed: true);
  final idx = text.indexOf('\r\n\r\n');
  if (idx < 0) {
    final rewritten = rewriteOrigins(text, origins, toCamera: toCamera);
    if (rewritten == text) return raw;
    return Uint8List.fromList(utf8.encode(rewritten));
  }
  var head = text.substring(0, idx);
  var body = text.substring(idx + 4);
  head = rewriteOrigins(head, origins, toCamera: toCamera);
  body = rewriteOrigins(body, origins, toCamera: toCamera);
  final bodyLen = utf8.encode(body).length;
  if (RegExp(r'^content-length:', caseSensitive: false, multiLine: true)
      .hasMatch(head)) {
    head = head.replaceAllMapped(
      RegExp(r'^(Content-Length):\s*\d+', caseSensitive: false, multiLine: true),
      (m) => '${m[1]}: $bodyLen',
    );
  }
  final out = '$head\r\n\r\n$body';
  if (out == text) return raw;
  return Uint8List.fromList(utf8.encode(out));
}

int _indexOfCrlfCrlf(List<int> buffer) {
  for (var i = 0; i < buffer.length - 3; i++) {
    if (buffer[i] == 13 &&
        buffer[i + 1] == 10 &&
        buffer[i + 2] == 13 &&
        buffer[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}

({String startLine, Map<String, String> headers}) _parseHeaders(String headerText) {
  final lines = headerText.split('\r\n');
  final startLine = lines.isEmpty ? '' : lines.first;
  final headers = <String, String>{};
  for (var i = 1; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) continue;
    final colon = line.indexOf(':');
    if (colon <= 0) continue;
    final name = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    headers[name] = value;
  }
  return (startLine: startLine, headers: headers);
}

String _headerName(String lower) {
  switch (lower) {
    case 'cseq':
      return 'CSeq';
    case 'content-length':
      return 'Content-Length';
    case 'content-type':
      return 'Content-Type';
    case 'content-base':
      return 'Content-Base';
    case 'transport':
      return 'Transport';
    case 'session':
      return 'Session';
    case 'user-agent':
      return 'User-Agent';
    case 'accept':
      return 'Accept';
    case 'range':
      return 'Range';
    default:
      if (lower.isEmpty) return lower;
      return lower[0].toUpperCase() + lower.substring(1);
  }
}

/// Tracks camera RTP clock vs wall clock. Drift grows ~1 ms/s on Camera-X1
/// while mpv `demuxer-cache-duration` stays ~0 — use this to trigger live-edge
/// `drop-buffers` in the player, not proxy queue depth.
class RtspRtpClockTracker {
  RtspRtpClockTracker({this.clockHz = 90000});

  final int clockHz;

  DateTime? _anchorWall;
  int? _anchorRtp;
  int? _latestRtp;
  var packets = 0;

  /// Positive when camera RTP clock runs ahead of wall clock (ms).
  /// Returns 0 during [warmupWallMs] / low packet count, or when RTP wraps.
  double get driftMs {
    final wall0 = _anchorWall;
    final rtp0 = _anchorRtp;
    final rtpN = _latestRtp;
    if (wall0 == null || rtp0 == null || rtpN == null) return 0;
    final wallMs = DateTime.now().difference(wall0).inMicroseconds / 1000.0;
    if (wallMs < warmupWallMs || packets < minPackets) return 0;
    final rtpMs = rtpTimestampDeltaMs(rtpN, rtp0, clockHz: clockHz);
    // RTP 32-bit wrap or a bad anchor looks like multi-hour drift — ignore.
    if (rtpMs > wallMs + maxAheadMs || rtpMs + maxBehindMs < wallMs) {
      return 0;
    }
    final drift = rtpMs - wallMs;
    if (drift < 0 || drift > maxAheadMs) return 0;
    return drift;
  }

  /// Ignore drift-based live-edge until the session is stable.
  static const double warmupWallMs = 3000;

  static const int minPackets = 400;

  /// Max believable positive drift (ms) for catch-up triggers.
  static const double maxAheadMs = 2000;
  static const double maxBehindMs = 500;

  void observeRtp(Uint8List rtpPacket) {
    final ts = parseRtpTimestamp(rtpPacket);
    if (ts == null) return;
    packets++;
    final now = DateTime.now();
    _anchorWall ??= now;
    _anchorRtp ??= ts;
    _latestRtp = ts;
  }

  /// Call after mpv live-edge trim so drift measures slack since last sync.
  void resetAnchor() {
    final rtpN = _latestRtp;
    if (rtpN != null) {
      _anchorRtp = rtpN;
      _anchorWall = DateTime.now();
    } else {
      _anchorWall = null;
      _anchorRtp = null;
    }
  }

  void reset() {
    _anchorWall = null;
    _anchorRtp = null;
    _latestRtp = null;
    packets = 0;
  }

  /// Latest RTP timestamp as media seconds since [observeRtp] anchor.
  double get latestMediaSec {
    final rtp0 = _anchorRtp;
    final rtpN = _latestRtp;
    if (rtp0 == null || rtpN == null) return 0;
    return rtpTimestampDeltaMs(rtpN, rtp0, clockHz: clockHz) / 1000.0;
  }

  /// Wall ms since anchor minus RTP media ms for [rtpTs].
  ///
  /// Steady live: positive ≈ pipeline slack before proxy (encode + network +
  /// RTSP). Compare to stopwatch glass-to-glass.
  double ingressLagMs(int rtpTs) {
    final w0 = _anchorWall;
    final r0 = _anchorRtp;
    if (w0 == null || r0 == null) return 0;
    final wallMs = DateTime.now().difference(w0).inMicroseconds / 1000.0;
    if (wallMs < warmupWallMs || packets < minPackets) return 0;
    final mediaMs = rtpTimestampDeltaMs(rtpTs, r0, clockHz: clockHz);
    final lag = wallMs - mediaMs;
    if (lag < 0 || lag > maxAheadMs) return 0;
    return lag;
  }
}

/// Tracks per-frame ingress lag at the sanitize proxy (layer ④).
class RtspIngressLagTracker {
  int? lastLagMs;
  int? lastIdrLagMs;
  int? emaLagMs;
  var maxLagMs = 0;
  int? _lastRtpTimestamp;

  void reset() {
    lastLagMs = null;
    lastIdrLagMs = null;
    emaLagMs = null;
    maxLagMs = 0;
    _lastRtpTimestamp = null;
  }

  /// Call after [RtspRtpClockTracker.observeRtp] on a new video RTP timestamp.
  void onVideoRtp({
    required RtspRtpClockTracker clock,
    required int rtpTimestamp,
    required bool isIdr,
  }) {
    if (rtpTimestamp == _lastRtpTimestamp) return;
    _lastRtpTimestamp = rtpTimestamp;
    final lag = clock.ingressLagMs(rtpTimestamp).round();
    if (lag <= 0) return;
    lastLagMs = lag;
    if (isIdr) lastIdrLagMs = lag;
    emaLagMs = emaLagMs == null
        ? lag
        : (emaLagMs! * 0.9 + lag * 0.1).round();
    if (lag > maxLagMs) maxLagMs = lag;
  }

  /// After live-edge trim — keep session max, clear short-term EMA.
  void resetShortTerm() {
    lastLagMs = null;
    lastIdrLagMs = null;
    emaLagMs = null;
    _lastRtpTimestamp = null;
  }
}

/// Wall-clock latency from video RTP ingress at proxy to next mpv display tick.
class RtspIngressPixelLatencyTracker {
  int? _pendingRtpWallMs;
  int? _pendingIdrWallMs;
  int? _pendingFrameWallMs;
  var _rtpPending = false;
  var _idrPending = false;
  var _framePending = false;
  int? _lastRtpToPixelMs;
  int? _lastIdrToPixelMs;
  int? _lastFrameToPixelMs;
  int? _lastRtpTimestamp;
  var _recvFrameCount = 0;
  final Stopwatch _wall = Stopwatch()..start();

  int get recvFrameCount => _recvFrameCount;

  int? get lastRtpToPixelMs => _lastRtpToPixelMs;

  int? get lastIdrToPixelMs => _lastIdrToPixelMs;

  int? get lastFrameToPixelMs => _lastFrameToPixelMs;

  int get wallElapsedMs => _wall.elapsedMilliseconds;

  void reset() {
    resetFrameCounts();
    _wall
      ..reset()
      ..start();
  }

  /// Reset recv frame tally after live-edge trim (keep wall stopwatch).
  void resetFrameCounts() {
    _pendingRtpWallMs = null;
    _pendingIdrWallMs = null;
    _pendingFrameWallMs = null;
    _rtpPending = false;
    _idrPending = false;
    _framePending = false;
    _lastRtpToPixelMs = null;
    _lastIdrToPixelMs = null;
    _lastFrameToPixelMs = null;
    _lastRtpTimestamp = null;
    _recvFrameCount = 0;
  }

  void onVideoRtp({required bool isIdr, int? rtpTimestamp}) {
    final now = _wall.elapsedMilliseconds;
    _pendingRtpWallMs = now;
    _rtpPending = true;
    if (isIdr) {
      _pendingIdrWallMs = now;
      _idrPending = true;
    }
    if (rtpTimestamp != null && rtpTimestamp != _lastRtpTimestamp) {
      _lastRtpTimestamp = rtpTimestamp;
      _recvFrameCount++;
      _pendingFrameWallMs = now;
      _framePending = true;
    }
  }

  /// Call on mpv width/position update.
  RtspPixelLatencySample samplePixelUpdate() {
    int? rtpMs;
    int? idrMs;
    int? frameMs;
    if (_rtpPending && _pendingRtpWallMs != null) {
      rtpMs = _wall.elapsedMilliseconds - _pendingRtpWallMs!;
      _lastRtpToPixelMs = rtpMs;
      _rtpPending = false;
    }
    if (_idrPending && _pendingIdrWallMs != null) {
      idrMs = _wall.elapsedMilliseconds - _pendingIdrWallMs!;
      _lastIdrToPixelMs = idrMs;
      _idrPending = false;
    }
    if (_framePending && _pendingFrameWallMs != null) {
      frameMs = _wall.elapsedMilliseconds - _pendingFrameWallMs!;
      _lastFrameToPixelMs = frameMs;
      _framePending = false;
    }
    return RtspPixelLatencySample(
      rtpToPixelMs: rtpMs,
      idrToPixelMs: idrMs,
      frameToPixelMs: frameMs,
    );
  }
}

class RtspPixelLatencySample {
  const RtspPixelLatencySample({
    this.rtpToPixelMs,
    this.idrToPixelMs,
    this.frameToPixelMs,
  });

  final int? rtpToPixelMs;
  final int? idrToPixelMs;
  final int? frameToPixelMs;
}

/// Measures camera GOP from consecutive IDR RTP timestamps.
class RtspIdrPeriodTracker {
  int? _lastIdrWallMs;
  int? _lastIdrRtp;
  var _idrCount = 0;
  int? lastGopWallMs;
  double? lastGopMediaMs;

  int get idrCount => _idrCount;

  void reset() {
    _lastIdrWallMs = null;
    _lastIdrRtp = null;
    _idrCount = 0;
    lastGopWallMs = null;
    lastGopMediaMs = null;
  }

  /// After live-edge trim — keep last GOP interval but reset wall anchor.
  void resetWallAnchor() {
    _lastIdrWallMs = null;
  }

  /// Returns a log line when a full GOP interval is known (2nd IDR onward).
  String? onIdr({required int rtpTimestamp, required int wallMs}) {
    _idrCount++;
    String? line;
    if (_lastIdrWallMs != null && _lastIdrRtp != null) {
      lastGopWallMs = wallMs - _lastIdrWallMs!;
      lastGopMediaMs = rtpTimestampDeltaMs(rtpTimestamp, _lastIdrRtp!);
      line =
          'RTSP gop: wall=${lastGopWallMs}ms '
          'media=${lastGopMediaMs!.toStringAsFixed(0)}ms (#$_idrCount)';
    }
    _lastIdrWallMs = wallMs;
    _lastIdrRtp = rtpTimestamp;
    return line;
  }
}

/// Deprecated alias — use [RtspIngressPixelLatencyTracker].
typedef RtspIdrPixelLatencyTracker = RtspIngressPixelLatencyTracker;

/// Aligns mpv [time-pos] with proxy RTP media seconds for backlog measurement.
class RtspRtpMpvTimelineAligner {
  double? _offsetSec;

  void reset() {
    _offsetSec = null;
  }

  /// Learn constant offset between display and recv once both timelines advance.
  void observe(double recvSec, double displaySec) {
    if (recvSec < 0.3 || displaySec < 0.3) return;
    final delta = displaySec - recvSec;
    _offsetSec = _offsetSec == null ? delta : _offsetSec! * 0.9 + delta * 0.1;
  }

  double alignedDisplaySec(double displaySec) =>
      _offsetSec == null ? displaySec : displaySec - _offsetSec!;

  int backlogMs(double recvSec, double displaySec) =>
      ((recvSec - alignedDisplaySec(displaySec)) * 1000).round();
}

/// RTP timestamp (90 kHz clock) from an RTP packet, or null if invalid.
int? parseRtpTimestamp(Uint8List rtpPacket) {
  if (rtpPacket.length < 8) return null;
  if ((rtpPacket[0] >> 6) != 2) return null;
  return (rtpPacket[4] << 24) |
      (rtpPacket[5] << 16) |
      (rtpPacket[6] << 8) |
      rtpPacket[7];
}

/// Milliseconds between two RTP timestamps (handles 32-bit wrap).
double rtpTimestampDeltaMs(int later, int earlier, {int clockHz = 90000}) {
  var delta = later - earlier;
  if (delta < 0) delta += 0x100000000;
  return delta * 1000.0 / clockHz;
}

/// True if [rtpPacket] (full RTP, no RTSP `$` header) carries H264 IDR.
///
/// Supports single NAL, FU-A (start bit), and STAP-A. Used so live-edge
/// catch-up only discards data before a keyframe — mid-GOP drops 花屏.
bool isH264IdrRtpPacket(Uint8List rtpPacket) {
  return describeH264RtpNal(rtpPacket)?.isIdr ?? false;
}

/// Parsed H264 NAL info from an RTP packet (for diagnostics / IDR detect).
class H264RtpNalInfo {
  const H264RtpNalInfo({
    required this.nalType,
    required this.isIdr,
    this.fuNote,
  });

  final int nalType;
  final bool isIdr;
  final String? fuNote;
}

H264RtpNalInfo? describeH264RtpNal(Uint8List rtpPacket) {
  if (rtpPacket.length < 13) return null;
  if ((rtpPacket[0] >> 6) != 2) return null;

  var offset = 12;
  offset += (rtpPacket[0] & 0x0f) * 4;
  if ((rtpPacket[0] & 0x10) != 0) {
    if (rtpPacket.length < offset + 4) return null;
    final extWords = (rtpPacket[offset + 2] << 8) | rtpPacket[offset + 3];
    offset += 4 + extWords * 4;
  }
  if (rtpPacket.length <= offset) return null;

  final nalType = rtpPacket[offset] & 0x1f;
  if (nalType >= 1 && nalType <= 23) {
    return H264RtpNalInfo(nalType: nalType, isIdr: nalType == 5);
  }
  if (nalType == 28) {
    if (rtpPacket.length <= offset + 1) {
      return H264RtpNalInfo(nalType: nalType, isIdr: false, fuNote: 'fu-short');
    }
    final fu = rtpPacket[offset + 1];
    final fuType = fu & 0x1f;
    final start = (fu & 0x80) != 0;
    final end = (fu & 0x40) != 0;
    return H264RtpNalInfo(
      nalType: nalType,
      isIdr: start && fuType == 5,
      fuNote: 'fuType=$fuType${start ? ',S' : ''}${end ? ',E' : ''}',
    );
  }
  if (nalType == 24) {
    var i = offset + 1;
    var hasIdr = false;
    while (i + 2 <= rtpPacket.length) {
      final size = (rtpPacket[i] << 8) | rtpPacket[i + 1];
      i += 2;
      if (size <= 0 || i + size > rtpPacket.length) break;
      if ((rtpPacket[i] & 0x1f) == 5) hasIdr = true;
      i += size;
    }
    return H264RtpNalInfo(nalType: nalType, isIdr: hasIdr, fuNote: 'stap-a');
  }
  return H264RtpNalInfo(nalType: nalType, isIdr: false);
}

/// Queues interleaved RTP; when backlog exceeds [softCapBytes] or [driftMs]
/// passes [catchUpDriftMs], the next video IDR replaces older queued frames.
class KeyframeLiveQueue {
  KeyframeLiveQueue({
    this.softCapBytes = 10 * 1024,
    this.hardCapBytes = 64 * 1024,
    this.catchUpDriftMs = 120,
  });

  final int softCapBytes;
  final int hardCapBytes;

  /// IDR catch-up when RTP-wall drift exceeds this (ms).
  final double catchUpDriftMs;

  final List<Uint8List> _frames = <Uint8List>[];
  var bytes = 0;
  var catchUps = 0;
  var skippedWaitingIdr = 0;

  bool get isEmpty => _frames.isEmpty;

  int get frameCount => _frames.length;

  void addInterleaved(Uint8List frame, {double driftMs = 0}) {
    if (frame.length < 4 || frame[0] != 0x24) return;
    final channel = frame[1];
    final rtp = Uint8List.sublistView(frame, 4);
    final idr = channel == 0 && isH264IdrRtpPacket(rtp);

    // Never drop mid-GOP. Catch up on IDR when queued bytes or RTP drift
    // says we are behind live wall clock.
    if (idr &&
        (bytes >= softCapBytes || driftMs >= catchUpDriftMs)) {
      _frames.clear();
      bytes = 0;
      catchUps++;
    }

    _frames.add(frame);
    bytes += frame.length;
  }

  Uint8List? takeBatch({int maxBatch = 8192}) {
    if (_frames.isEmpty) return null;
    final parts = <Uint8List>[];
    var n = 0;
    while (_frames.isNotEmpty && n < maxBatch) {
      final frame = _frames.removeAt(0);
      bytes -= frame.length;
      parts.add(frame);
      n += frame.length;
    }
    if (parts.length == 1) return parts.first;
    final out = Uint8List(n);
    var offset = 0;
    for (final part in parts) {
      out.setRange(offset, offset + part.length, part);
      offset += part.length;
    }
    return out;
  }
}

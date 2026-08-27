import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/video/rtsp_sanitize.dart';

void main() {
  const origins = RtspOrigins(
    camera: 'rtsp://192.168.42.1',
    local: 'rtsp://127.0.0.1:8554',
  );

  test('parseRtpTimestamp and delta handle 90 kHz clock', () {
    final rtp = Uint8List.fromList([
      0x80, 0x60, 0x00, 0x01, 0x00, 0x00, 0x03, 0xe8, 0x00, 0x00, 0x00, 0x00,
      0x41,
    ]);
    expect(parseRtpTimestamp(rtp), 1000);
    expect(rtpTimestampDeltaMs(1000 + 9000, 1000), closeTo(100.0, 0.01));
  });

  test('detects H264 IDR in single NAL and FU-A RTP', () {
    // RTP v2 header (12 bytes) + IDR NAL type 5
    final idr = Uint8List.fromList([
      0x80, 0x60, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      0x65, 0x88, 0x84, 0x00,
    ]);
    expect(isH264IdrRtpPacket(idr), isTrue);

    // P-slice NAL type 1
    final p = Uint8List.fromList([
      0x80, 0x60, 0x00, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      0x41, 0x9a, 0x00, 0x00,
    ]);
    expect(isH264IdrRtpPacket(p), isFalse);

    // FU-A start of IDR (type 28, fu type 5, start bit)
    final fuIdr = Uint8List.fromList([
      0x80, 0x60, 0x00, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      0x1c, 0x85, 0x00, 0x00,
    ]);
    expect(isH264IdrRtpPacket(fuIdr), isTrue);
  });

  test('IngressPixelLatencyTracker counts recv frames by RTP timestamp', () {
    final j = RtspIngressPixelLatencyTracker();
    j.onVideoRtp(isIdr: false, rtpTimestamp: 1000);
    expect(j.recvFrameCount, 1);
    j.onVideoRtp(isIdr: false, rtpTimestamp: 1000);
    expect(j.recvFrameCount, 1);
    j.onVideoRtp(isIdr: false, rtpTimestamp: 7000);
    expect(j.recvFrameCount, 2);
  });

  test('IdrPeriodTracker measures GOP wall and media intervals', () {
    final p = RtspIdrPeriodTracker();
    expect(p.onIdr(rtpTimestamp: 0, wallMs: 0), isNull);
    final line = p.onIdr(rtpTimestamp: 90000, wallMs: 1000);
    expect(line, contains('wall=1000ms'));
    expect(line, contains('media=1000ms'));
    expect(p.lastGopWallMs, 1000);
    expect(p.lastGopMediaMs, closeTo(1000, 0.01));
  });

  test('RtpMpvTimelineAligner removes constant display/recv offset', () {
    final a = RtspRtpMpvTimelineAligner();
    a.observe(1.0, 3.7);
    a.observe(2.0, 4.7);
    expect(a.backlogMs(5.0, 7.7), 0);
  });

  test('ingress lag is wall minus RTP media since anchor', () {
    // wall +1600ms, media +1000ms → 600ms slack before proxy.
    const anchorRtp = 0;
    const laterRtp = 90000 + 90000; // 2s media @ 90 kHz
    final mediaMs = rtpTimestampDeltaMs(laterRtp, anchorRtp);
    const wallMs = 2600.0;
    expect(wallMs - mediaMs, closeTo(600, 0.01));
  });

  test('IngressLagTracker dedupes same RTP timestamp', () {
    final clock = RtspRtpClockTracker();
    final lag = RtspIngressLagTracker();
    final rtp = Uint8List.fromList([
      0x80, 0x60, 0x00, 0x01, 0x00, 0x00, 0x03, 0xe8, 0x00, 0x00, 0x00, 0x00,
      0x41,
    ]);
    for (var i = 0; i < 401; i++) {
      clock.observeRtp(rtp);
    }
    lag.onVideoRtp(clock: clock, rtpTimestamp: 1000, isIdr: false);
    final afterFirst = lag.maxLagMs;
    lag.onVideoRtp(clock: clock, rtpTimestamp: 1000, isIdr: false);
    expect(lag.maxLagMs, afterFirst);
  });

  test('KeyframeLiveQueue catches up on IDR when RTP drift exceeds threshold', () {
    final q = KeyframeLiveQueue(catchUpDriftMs: 100);

    Uint8List wrap(Uint8List rtp) {
      final out = Uint8List(4 + rtp.length);
      out[0] = 0x24;
      out[1] = 0;
      out[2] = (rtp.length >> 8) & 0xff;
      out[3] = rtp.length & 0xff;
      out.setRange(4, out.length, rtp);
      return out;
    }

    final p = wrap(
      Uint8List.fromList([
        0x80, 0x60, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 0, 0,
        0x41, 1, 2, 3,
      ]),
    );
    final idr = wrap(
      Uint8List.fromList([
        0x80, 0x60, 0x00, 0x02, 0, 0, 0, 0, 0, 0, 0, 0,
        0x65, 1, 2, 3,
      ]),
    );

    q.addInterleaved(p, driftMs: 50);
    expect(q.catchUps, 0);
    q.addInterleaved(idr, driftMs: 150);
    expect(q.catchUps, 1);
    expect(q.bytes, idr.length);
  });

  test('KeyframeLiveQueue catches up only on IDR when over soft cap', () {
    final q = KeyframeLiveQueue(softCapBytes: 20, hardCapBytes: 100);

    Uint8List wrap(Uint8List rtp) {
      final out = Uint8List(4 + rtp.length);
      out[0] = 0x24;
      out[1] = 0;
      out[2] = (rtp.length >> 8) & 0xff;
      out[3] = rtp.length & 0xff;
      out.setRange(4, out.length, rtp);
      return out;
    }

    final p = wrap(
      Uint8List.fromList([
        0x80, 0x60, 0x00, 0x01, 0, 0, 0, 0, 0, 0, 0, 0,
        0x41, 1, 2, 3, 4, 5, 6, 7, 8, 9,
      ]),
    );
    final idr = wrap(
      Uint8List.fromList([
        0x80, 0x60, 0x00, 0x02, 0, 0, 0, 0, 0, 0, 0, 0,
        0x65, 1, 2, 3, 4, 5, 6, 7, 8, 9,
      ]),
    );

    q.addInterleaved(p);
    q.addInterleaved(p);
    expect(q.catchUps, 0);
    expect(q.bytes, greaterThan(20));
    q.addInterleaved(idr);
    expect(q.catchUps, 1);
    expect(q.bytes, idr.length);
  });

  test('buildRtspTeardown includes session and control URL', () {
    final req = buildRtspTeardown(
      controlUrl: 'rtsp://192.168.42.1/live',
      cSeq: 7,
      sessionId: 'abc123',
    );
    expect(req, contains('TEARDOWN rtsp://192.168.42.1/live RTSP/1.0'));
    expect(req, contains('CSeq: 7'));
    expect(req, contains('Session: abc123'));
    expect(req, endsWith('\r\n\r\n'));
  });

  test('forwards GET_PARAMETER; drops RTCP; splices after first RTP', () {
    final policy = RtspSanitizePolicy();
    expect(
      policy.onClientFrame(
        RtspFrame.message(
          startLine: 'OPTIONS rtsp://127.0.0.1:8554/live RTSP/1.0',
          headers: const {'cseq': '1'},
          body: Uint8List(0),
        ),
      ),
      RtspClientAction.forward,
    );
    expect(
      policy.onClientFrame(
        RtspFrame.message(
          startLine: 'PLAY rtsp://127.0.0.1:8554/live RTSP/1.0',
          headers: const {'cseq': '4'},
          body: Uint8List(0),
        ),
      ),
      RtspClientAction.forward,
    );
    expect(policy.playSeen, isTrue);
    expect(policy.spliceCameraToClient, isFalse);
    expect(
      policy.onClientFrame(
        RtspFrame.message(
          startLine: 'GET_PARAMETER rtsp://127.0.0.1:8554/live RTSP/1.0',
          headers: const {'cseq': '5', 'session': 'abc'},
          body: Uint8List(0),
        ),
      ),
      RtspClientAction.forward,
    );
    expect(
      policy.onClientFrame(
        RtspFrame.interleaved(channel: 1, payload: Uint8List.fromList([1, 2])),
      ),
      RtspClientAction.drop,
    );
    policy.onCameraFrame(
      RtspFrame.interleaved(channel: 0, payload: Uint8List.fromList([1, 2])),
    );
    expect(policy.spliceCameraToClient, isTrue);
  });

  test('rewrites DESCRIBE URLs and Content-Length', () {
    const sdp = 'c=IN IP4 192.168.42.1\r\n'
        'a=control:rtsp://192.168.42.1/live/track1\r\n';
    final frame = RtspFrame.message(
      startLine: 'RTSP/1.0 200 OK',
      headers: {
        'cseq': '2',
        'content-type': 'application/sdp',
        'content-base': 'rtsp://192.168.42.1/live/',
        'content-length': '${utf8.encode(sdp).length}',
      },
      body: Uint8List.fromList(utf8.encode(sdp)),
    );
    final encoded = encodeRtspMessage(frame, origins, toCamera: false);
    final text = utf8.decode(encoded);
    expect(text, contains('rtsp://127.0.0.1:8554/live/track1'));
    expect(text, contains('IN IP4 127.0.0.1'));
    expect(text, isNot(contains('192.168.42.1')));
    expect(text, contains('Content-Length: '));
  });

  test('rewrites :554 URLs before host-only and keeps headers', () {
    const sdp = 'c=IN IP4 192.168.42.1\r\n'
        'a=control:rtsp://192.168.42.1:554/live/track1\r\n';
    final bodyLen = utf8.encode(sdp).length;
    final raw = utf8.encode(
      'RTSP/1.0 200 OK\r\n'
      'CSeq: 2\r\n'
      'Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n'
      'Content-Type: application/sdp\r\n'
      'Content-Base: rtsp://192.168.42.1:554/live/\r\n'
      'Content-Length: $bodyLen\r\n'
      '\r\n'
      '$sdp',
    );
    final text = utf8.decode(
      rewriteRawRtspMessage(
        Uint8List.fromList(raw),
        origins,
        toCamera: false,
      ),
    );
    expect(text, contains('rtsp://127.0.0.1:8554/live/track1'));
    expect(text, contains('Transport: RTP/AVP/TCP;unicast;interleaved=0-1'));
    expect(text, contains('IN IP4 127.0.0.1'));
    expect(text, isNot(contains('192.168.42.1')));
    expect(text, isNot(contains(':8554:554')));
  });

  test('consumeRtspFrame parses interleaved and requests', () {
    final interleaved = encodeInterleaved(
      channel: 0,
      payload: Uint8List.fromList([9, 8, 7]),
    );
    final taken = consumeRtspFrame(interleaved);
    expect(taken.consumed, interleaved.length);
    expect(taken.frame?.interleaved, isTrue);
    expect(taken.frame?.channel, 0);
    expect(taken.frame?.payload, [9, 8, 7]);

    final req = utf8.encode(
      'GET_PARAMETER rtsp://127.0.0.1:8554/live RTSP/1.0\r\n'
      'CSeq: 8\r\n'
      'Session: abc\r\n'
      '\r\n',
    );
    final msg = consumeRtspFrame(req);
    expect(msg.frame?.method, 'GET_PARAMETER');
    expect(msg.frame?.header('cseq'), '8');
    expect(msg.frame?.header('session'), 'abc');
  });
}

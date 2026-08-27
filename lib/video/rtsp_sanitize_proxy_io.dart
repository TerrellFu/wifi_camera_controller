import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'rtsp_latency_lab.dart';
import 'rtsp_sanitize.dart';
import 'rtsp_startup_profile.dart';

/// Loopback RTSP proxy: one client (MediaMTX / media_kit), one TCP pull to X1.
class RtspSanitizeProxy {
  RtspSanitizeProxy({RtspStartupProfile? profile}) : _profile = profile;

  ServerSocket? _server;
  Socket? _camera;
  Socket? _client;
  StreamSubscription<Socket>? _acceptSub;
  RtspOrigins? _origins;
  Uri? _cameraUri;
  var _stopped = false;
  String? _sessionId;
  String? _controlUrl;
  var _teardownCSeq = 1;
  Future<void>? _cameraCloseInFlight;
  final RtspRtpClockTracker _rtpClock = RtspRtpClockTracker();
  final RtspIngressLagTracker _ingressLag = RtspIngressLagTracker();
  final RtspIngressPixelLatencyTracker _ingressPixel =
      RtspIngressPixelLatencyTracker();
  final RtspIdrPeriodTracker _idrPeriod = RtspIdrPeriodTracker();
  final RtspStartupProfile? _profile;
  _KeyframeLiveWriter? _liveOut;

  String? localUrl;

  /// Proxy→mpv splice queue (0 = not holding frames).
  int get spliceQueueFrames => _liveOut?.queuedFrames ?? 0;

  int get spliceQueueBytes => _liveOut?.queuedBytes ?? 0;

  double get rtpDriftMs => _rtpClock.driftMs;

  double get latestMediaSec => _rtpClock.latestMediaSec;

  int? get lastIngressLagMs => _ingressLag.lastLagMs;

  int? get ingressLagEmaMs => _ingressLag.emaLagMs;

  int get maxIngressLagMs => _ingressLag.maxLagMs;

  int? get lastIdrIngressLagMs => _ingressLag.lastIdrLagMs;

  RtspPixelLatencySample takePixelLatencySample() =>
      _ingressPixel.samplePixelUpdate();

  int? get lastRtpToPixelMs => _ingressPixel.lastRtpToPixelMs;

  int? get lastIdrToPixelMs => _ingressPixel.lastIdrToPixelMs;

  int? get lastFrameToPixelMs => _ingressPixel.lastFrameToPixelMs;

  int get recvFrameCount => _ingressPixel.recvFrameCount;

  void resetPipelineFrameCounts() => _ingressPixel.resetFrameCounts();

  int? get lastGopWallMs => _idrPeriod.lastGopWallMs;

  double? get lastGopMediaMs => _idrPeriod.lastGopMediaMs;

  void resetRtpClockAnchor() {
    _rtpClock.resetAnchor();
    _ingressPixel.resetFrameCounts();
    _idrPeriod.resetWallAnchor();
    _ingressLag.resetShortTerm();
  }

  Future<String> start(String cameraUrl) async {
    _rtpClock.reset();
    _ingressLag.reset();
    _ingressPixel.reset();
    _idrPeriod.reset();
    final cameraUri = Uri.parse(cameraUrl);
    _cameraUri = cameraUri;
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _profile?.mark('proxy.bind');
    localUrl = Uri(
      scheme: 'rtsp',
      host: '127.0.0.1',
      port: _server!.port,
      path: cameraUri.path.isEmpty ? '/live' : cameraUri.path,
    ).toString();
    _origins = RtspOrigins(
      camera:
          'rtsp://${cameraUri.host}${cameraUri.hasPort ? ':${cameraUri.port}' : ''}',
      local: 'rtsp://127.0.0.1:${_server!.port}',
    );
    _acceptSub = _server!.listen((socket) {
      unawaited(_onClient(socket));
    });
    return localUrl!;
  }

  Future<void> _onClient(Socket client) async {
    if (_client != null || _stopped) {
      client.destroy();
      return;
    }
    _profile?.mark('client.accept');
    _client = client;
    try {
      client.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    // Modest buffers: tiny windows caused underruns/stutter on soft-decode.
    _setTcpBufs(
      client,
      bytes: rtspTcpRcvBufBytes(cameraSide: false),
      label: 'client',
    );

    final cameraUri = _cameraUri!;
    try {
      final camera = await Socket.connect(
        cameraUri.host,
        cameraUri.hasPort ? cameraUri.port : 554,
        timeout: const Duration(seconds: 5),
      );
      try {
        camera.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}
      _setTcpBufs(
        camera,
        bytes: rtspTcpRcvBufBytes(cameraSide: true),
        label: 'camera',
      );
      _camera = camera;
      _sessionId = null;
      _teardownCSeq = 1;
      final path = cameraUri.path.isEmpty ? '/live' : cameraUri.path;
      final port = cameraUri.hasPort ? ':${cameraUri.port}' : '';
      _controlUrl = 'rtsp://${cameraUri.host}$port$path';
      _profile?.mark('camera.tcp');
    } catch (error) {
      rtspStartupLog('RTSP profile: camera.tcp FAILED $error');
      client.destroy();
      _client = null;
      return;
    }

    final origins = _origins!;
    final policy = RtspSanitizePolicy();
    unawaited(
      _pump(
        from: client,
        to: _camera!,
        origins: origins,
        policy: policy,
        clientToCamera: true,
      ),
    );
    final liveOut = _KeyframeLiveWriter(client, rtpClock: _rtpClock);
    _liveOut = liveOut;
    unawaited(
      _pump(
        from: _camera!,
        to: client,
        origins: origins,
        policy: policy,
        clientToCamera: false,
        rtpClock: _rtpClock,
        liveOut: liveOut,
      ),
    );
  }

  Future<void> _pump({
    required Socket from,
    required Socket to,
    required RtspOrigins origins,
    required RtspSanitizePolicy policy,
    required bool clientToCamera,
    RtspRtpClockTracker? rtpClock,
    _KeyframeLiveWriter? liveOut,
  }) async {
    final buffer = <int>[];
    final out = liveOut;
    try {
      await for (final chunk in from) {
        if (_stopped) break;
        buffer.addAll(chunk);
        while (true) {
          final taken = consumeRtspFrame(buffer);
          if (taken.consumed == 0) break;
          final raw = Uint8List.fromList(buffer.sublist(0, taken.consumed));
          buffer.removeRange(0, taken.consumed);
          final frame = taken.frame;
          if (frame == null) continue;

          if (clientToCamera) {
            final action = policy.onClientFrame(frame);
            if (action == RtspClientAction.drop) continue;
            _markClientRtsp(frame);
            to.add(rewriteRawRtspMessage(raw, origins, toCamera: true));
          } else {
            policy.onCameraFrame(frame);
            _noteCameraRtspResponse(frame);
            if (frame.interleaved && frame.channel == 0) {
              final payload = frame.payload;
              rtpClock?.observeRtp(payload);
              final isIdr = isH264IdrRtpPacket(payload);
              final rtpTs = parseRtpTimestamp(payload);
              _ingressPixel.onVideoRtp(
                isIdr: isIdr,
                rtpTimestamp: rtpTs,
              );
              if (rtpTs != null) {
                _ingressLag.onVideoRtp(
                  clock: _rtpClock,
                  rtpTimestamp: rtpTs,
                  isIdr: isIdr,
                );
              }
              if (isIdr) {
                final idrLag = _ingressLag.lastIdrLagMs;
                if (idrLag != null) {
                  rtspLabLog('ingress-lag idr=${idrLag}ms ema=${_ingressLag.emaLagMs}ms');
                }
                if (rtpTs != null) {
                  final gopLine = _idrPeriod.onIdr(
                    rtpTimestamp: rtpTs,
                    wallMs: _ingressPixel.wallElapsedMs,
                  );
                  if (gopLine != null) rtspStartupLog(gopLine);
                }
              }
            }
            _markCameraFrame(frame, policy);
            if (policy.spliceCameraToClient && frame.interleaved) {
              out!.addRtp(raw);
            } else if (frame.interleaved) {
              to.add(raw);
            } else {
              final rewritten =
                  rewriteRawRtspMessage(raw, origins, toCamera: false);
              if (policy.spliceCameraToClient) {
                out!.addControl(rewritten);
              } else {
                to.add(rewritten);
              }
            }
          }
        }
      }
    } catch (_) {
    } finally {
      out?.close();
      if (identical(_liveOut, out)) _liveOut = null;
      if (clientToCamera) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await _closeCameraGracefully(preferred: to);
        _client = null;
      } else {
        try {
          await to.close();
        } catch (_) {
          try {
            to.destroy();
          } catch (_) {}
        }
      }
    }
  }

  void _noteCameraRtspResponse(RtspFrame frame) {
    if (frame.interleaved) return;
    final session = frame.header('session');
    if (session != null && session.isNotEmpty) {
      _sessionId = session.split(';').first.trim();
    }
    final base = frame.header('content-base');
    if (base != null && base.isNotEmpty) {
      _controlUrl = base.trim();
    }
  }

  void _noteClientCSeq(RtspFrame frame) {
    if (frame.interleaved) return;
    final cSeq = int.tryParse(frame.header('cseq') ?? '');
    if (cSeq != null && cSeq >= _teardownCSeq) {
      _teardownCSeq = cSeq + 1;
    }
  }

  Future<void> _closeCameraGracefully({Socket? preferred}) async {
    if (_cameraCloseInFlight != null) {
      await _cameraCloseInFlight;
      return;
    }
    final camera = preferred ?? _camera;
    if (camera == null) return;
    if (!identical(camera, _camera)) {
      _camera = null;
    } else {
      _camera = null;
    }
    final future = _sendTeardownAndClose(camera);
    _cameraCloseInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_cameraCloseInFlight, future)) {
        _cameraCloseInFlight = null;
      }
    }
  }

  Future<void> _sendTeardownAndClose(Socket camera) async {
    try {
      final sessionId = _sessionId;
      final controlUrl = _controlUrl;
      if (sessionId != null &&
          sessionId.isNotEmpty &&
          controlUrl != null &&
          controlUrl.isNotEmpty) {
        final req = buildRtspTeardown(
          controlUrl: controlUrl,
          cSeq: _teardownCSeq,
          sessionId: sessionId,
        );
        camera.add(utf8.encode(req));
        _teardownCSeq++;
        _profile?.mark('rtsp.camera.teardown');
        await Future<void>.delayed(const Duration(milliseconds: 300));
      } else {
        rtspStartupLog(
          'RTSP profile: camera.close (no session, skip TEARDOWN)',
        );
      }
      await camera.close();
      _profile?.mark('rtsp.camera.closed');
    } catch (error) {
      rtspStartupLog('RTSP profile: camera.close FAILED $error');
      try {
        camera.destroy();
      } catch (_) {}
    }
  }

  void _markClientRtsp(RtspFrame frame) {
    if (frame.interleaved) return;
    _noteClientCSeq(frame);
    final method = frame.method;
    if (method != null) {
      _profile?.mark('rtsp.client.$method');
    }
  }

  void _markCameraFrame(RtspFrame frame, RtspSanitizePolicy policy) {
    if (frame.interleaved) {
      if (frame.channel == 0) {
        _profile?.mark('rtp.first');
        if (isH264IdrRtpPacket(frame.payload)) {
          _profile?.mark('rtp.first-idr');
        }
      }
      return;
    }
    final line = frame.startLine;
    if (line != null && line.startsWith('RTSP/1.0 200') && policy.playSeen) {
      _profile?.mark('rtsp.camera.play-ok');
    }
  }

  Future<void> stop() async {
    _stopped = true;
    await _acceptSub?.cancel();
    _acceptSub = null;
    final client = _client;
    _client = null;
    try {
      await client?.close();
    } catch (_) {
      try {
        client?.destroy();
      } catch (_) {}
    }
    await _closeCameraGracefully();
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
    _rtpClock.reset();
    _ingressLag.reset();
    _ingressPixel.reset();
    _idrPeriod.reset();
  }
}

void _setTcpBufs(
  Socket socket, {
  required int bytes,
  String label = '',
}) {
  // SO_SNDBUF=7, SO_RCVBUF=8 on Linux/Android/Windows.
  for (final name in const [7, 8]) {
    try {
      socket.setRawOption(
        RawSocketOption.fromInt(RawSocketOption.levelSocket, name, bytes),
      );
    } catch (_) {}
  }
  if (kRtspLatencyLab && label.isNotEmpty) {
    rtspLabLog('tcp rcvbuf $label=${bytes ~/ 1024}KB');
  }
}

class _KeyframeLiveWriter {
  _KeyframeLiveWriter(this._to, {RtspRtpClockTracker? rtpClock})
      : _rtpClock = rtpClock;

  final Socket _to;
  final RtspRtpClockTracker? _rtpClock;
  final KeyframeLiveQueue _rtp = KeyframeLiveQueue();
  final List<Uint8List> _control = <Uint8List>[];
  var _flushing = false;
  var _closed = false;

  int get queuedFrames => _rtp.frameCount;

  int get queuedBytes => _rtp.bytes;

  void addControl(Uint8List data) {
    if (_closed) return;
    _control.add(data);
    _pump();
  }

  void addRtp(Uint8List interleaved) {
    if (_closed) return;
    _rtp.addInterleaved(
      interleaved,
      driftMs: _rtpClock?.driftMs ?? 0,
    );
    _pump();
  }

  void close() {
    _closed = true;
    _control.clear();
    while (_rtp.takeBatch() != null) {}
  }

  void _pump() {
    if (_closed || _flushing) return;
    late final Uint8List batch;
    if (_control.isNotEmpty) {
      batch = _control.removeAt(0);
    } else {
      final next = _rtp.takeBatch();
      if (next == null) return;
      batch = next;
    }

    _flushing = true;
    try {
      _to.add(batch);
      unawaited(
        _to.flush().then((_) {
          _flushing = false;
          _pump();
        }).catchError((Object _) {
          _flushing = false;
        }),
      );
    } catch (_) {
      _flushing = false;
    }
  }
}

RtspSanitizeProxy createRtspSanitizeProxy({RtspStartupProfile? profile}) =>
    RtspSanitizeProxy(profile: profile);

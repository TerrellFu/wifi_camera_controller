import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/theme.dart';
import '../config/video_config.dart';
import '../bootstrap/vsync_latency_probe.dart';
import 'rtsp_diag_log.dart';
import 'rtsp_display_latency.dart';
import 'rtsp_hwdec_ab.dart';
import 'rtsp_latency_lab.dart';
import 'rtsp_sanitize.dart';
import 'rtsp_sanitize_proxy.dart';
import 'rtsp_startup_profile.dart';
import 'video_player_adapter.dart';

/// Android RTSP player backed by package:media_kit.
///
/// Camera-X1 freezes if the client SETUP-replays / hard-RST `:554`, or if
/// two clients pull at once. Open one sanitized TCP session while a live
/// page is visible; release it when leaving those pages or backgrounding.
class RtspVideoPlayerAdapter implements VideoPlayerAdapter {
  Player? _player;
  VideoController? _controller;
  RtspSanitizeProxy? _proxy;
  RtspStartupProfile? _startupProfile;
  StreamSubscription<int?>? _widthSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerLog>? _logSub;
  Timer? _liveEdgeTimer;
  Timer? _latencyTimer;
  Future<void>? _openInFlight;
  var _opened = false;
  var _hasFrame = false;
  int _epoch = 0;
  DateTime? _lastDropBuffers;
  DateTime? _lastPositionAdvanceAt;
  DateTime? _openedAt;
  var _loggedFirstFrame = false;
  var _startupTrimmed = false;
  var _stallRecoverAttempts = 0;
  var _sessionRecoverRequested = false;
  var _pausedForModeSwitch = false;
  /// After Adjust:Exit settle: wait for a new decode tick without drop-buffers.
  /// (drop-buffers after the camera stream gap leaves display=0 on this device.)
  var _awaitWithoutFlush = false;
  final RtspRtpMpvTimelineAligner _timelineAligner = RtspRtpMpvTimelineAligner();
  Duration _lastPosition = Duration.zero;
  double _lastRecvSecSeen = 0;
  DateTime? _awaitingFreshSince;
  Duration _positionAtAwaitStart = Duration.zero;
  Timer? _awaitEscalateTimer;
  /// Last [_surfaceGen] that already ran drop-buffers for a fresh paint.
  var _surfaceFlushGen = -1;
  /// Bumped when a live page awaits a fresh paint — new [Video] surface.
  var _surfaceGen = 0;
  DateTime? _liveEdgeSuppressedUntil;
  var _maxSpliceFrames = 0;
  var _maxSpliceBytes = 0;
  DateTime? _startupTrimmedAt;
  final RtspDisplayPathLatencyTracker _displayPath =
      RtspDisplayPathLatencyTracker();
  VsyncLatencyProbe? _vsyncProbe;
  var _displayProbeActive = false;
  var _displayProbeRegistered = false;

  void _onDisplayProbeFrame(Duration _) {
    if (!_displayProbeActive) return;
    _displayPath.noteSchedulerFrame();
  }

  static const _reopenCooldown = Duration(milliseconds: 2500);
  DateTime? _lastTearDownAt;

  static const _openTimeout = Duration(seconds: 12);
  static const _stopTimeout = Duration(seconds: 3);
  static const _disposeTimeout = Duration(seconds: 4);
  static const _liveEdgeDriftMs = 120.0;
  static const _liveEdgeCooldown = Duration(seconds: 3);
  /// Display stuck while RTP still advances — recover without reopening :554.
  static const _displayStall = Duration(milliseconds: 2500);
  static const _wifi = MethodChannel('wifi_camera_controller/wifi');

  @override
  VoidCallback? onVideoState;

  @override
  VoidCallback? onNeedsSessionRecover;

  @override
  bool get hasRenderedFrame => _hasFrame;

  /// Position clock advanced within the last few seconds.
  @override
  bool get isDisplayHealthy {
    if (!_opened) return false;
    // Soft mode-switch: never treat as healthy until a real post-settle tick.
    if (_pausedForModeSwitch || _awaitWithoutFlush) {
      final at = _lastPositionAdvanceAt;
      if (at == null) return false;
      return DateTime.now().difference(at) < const Duration(seconds: 3);
    }
    final openedAt = _openedAt;
    // Grace after open / mode-change reopen — first IDR can take ~2s.
    if (openedAt != null &&
        DateTime.now().difference(openedAt) < const Duration(seconds: 5)) {
      return true;
    }
    final at = _lastPositionAdvanceAt;
    if (at == null) return false;
    return DateTime.now().difference(at) < const Duration(seconds: 3);
  }

  @override
  void beginAwaitingFreshFrame() {
    // Remount must not flash the warm session's last texture. Keep spinner
    // until this surface has VO + drop-buffers + a newer decode tick.
    _awaitWithoutFlush = false;
    _surfaceGen++;
    _surfaceFlushGen = -1;
    _awaitingFreshSince = DateTime.now();
    _positionAtAwaitStart = _lastPosition;
    _setHasFrame(false);
    _awaitEscalateTimer?.cancel();
    _awaitEscalateTimer = Timer(const Duration(seconds: 3), () {
      if (_hasFrame || _awaitingFreshSince == null || !_opened) return;
      if (_pausedForModeSwitch) return;
      final advancedAt = _lastPositionAdvanceAt;
      final decodeAlive = advancedAt != null &&
          DateTime.now().difference(advancedAt) < const Duration(seconds: 2);
      if (decodeAlive) {
        rtspStartupLog('RTSP fresh-frame: retry surface flush (decode alive)');
        unawaited(_ensureFreshSurfaceFrame());
        return;
      }
      if (_sessionRecoverRequested) return;
      _sessionRecoverRequested = true;
      rtspStartupLog('RTSP fresh-frame: escalate reopen (decode dead)');
      onNeedsSessionRecover?.call();
    });
  }

  /// Mode-switch resume: wait for the next position tick — no drop-buffers.
  void _beginAwaitingModeSwitchFrame() {
    _awaitWithoutFlush = true;
    _awaitingFreshSince = DateTime.now();
    _positionAtAwaitStart = _lastPosition;
    _setHasFrame(false);
    _awaitEscalateTimer?.cancel();
    // GOP ~2s; allow two GOPs for IDR after camera restarts the stream.
    _awaitEscalateTimer = Timer(const Duration(seconds: 5), () {
      if (_hasFrame || _awaitingFreshSince == null || !_opened) return;
      if (_pausedForModeSwitch) return;
      final advancedAt = _lastPositionAdvanceAt;
      final decodeAlive = advancedAt != null &&
          DateTime.now().difference(advancedAt) < const Duration(seconds: 2);
      if (decodeAlive) {
        _clearAwaitingFresh();
        _setHasFrame(true);
        rtspStartupLog('RTSP mode-switch: mark frame (decode alive, no flush)');
        return;
      }
      // Recv advancing but display stuck → still do not drop-buffers; reopen.
      if (_sessionRecoverRequested) return;
      _sessionRecoverRequested = true;
      rtspStartupLog('RTSP mode-switch: escalate reopen (no decode after settle)');
      onNeedsSessionRecover?.call();
    });
  }

  void _setHasFrame(bool value) {
    if (_hasFrame == value) return;
    _hasFrame = value;
    onVideoState?.call();
  }

  void _clearAwaitingFresh() {
    _awaitingFreshSince = null;
    _awaitWithoutFlush = false;
    _awaitEscalateTimer?.cancel();
    _awaitEscalateTimer = null;
  }

  /// After remount: flush mpv so the new VO does not show the previous page's
  /// last texture, then wait for position to advance before revealing UI.
  Future<void> _ensureFreshSurfaceFrame() async {
    final gen = _surfaceGen;
    if (_hasFrame || _awaitingFreshSince == null || !_opened) return;
    // Mode-switch path: never drop-buffers — wait for natural decode ticks.
    if (_awaitWithoutFlush) {
      final player = _player;
      if (player == null) return;
      for (var i = 0; i < 100; i++) {
        if (_hasFrame || _awaitingFreshSince == null) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (_lastPosition > _positionAtAwaitStart ||
            player.state.position > _positionAtAwaitStart) {
          _clearAwaitingFresh();
          _onFirstFrame(player, 'mode-switch-tick');
          _setHasFrame(true);
          return;
        }
      }
      return;
    }
    final player = _player;
    if (player == null) return;

    for (var i = 0; i < 40; i++) {
      if (_hasFrame || gen != _surfaceGen || _awaitingFreshSince == null) {
        return;
      }
      if (await _hasAttachedVo(player)) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_hasFrame || gen != _surfaceGen || _awaitingFreshSince == null) return;
    if (!await _hasAttachedVo(player)) return;

    if (_surfaceFlushGen != gen) {
      _surfaceFlushGen = gen;
      final posBefore = player.state.position;
      _positionAtAwaitStart = _lastPosition;
      try {
        final native = player.platform as dynamic;
        await native.command(['drop-buffers']);
        _proxy?.resetRtpClockAnchor();
        _proxy?.resetPipelineFrameCounts();
        _timelineAligner.reset();
        _lastPosition = Duration.zero;
        _lastPositionAdvanceAt = null;
      } catch (_) {}
      rtspStartupLog('RTSP fresh-frame: surface flush gen=$gen');

      for (var i = 0; i < 80; i++) {
        if (_hasFrame || gen != _surfaceGen) return;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final moved = player.state.position > posBefore ||
            _lastPosition > _positionAtAwaitStart;
        if (!moved) continue;
        _clearAwaitingFresh();
        _onFirstFrame(player, 'surface-flush');
        _setHasFrame(true);
        return;
      }
      // Allow escalate timer to retry flush on the same surface.
      _surfaceFlushGen = -1;
      return;
    }

    // Flush already done; wait for a newer decode tick only.
    final posBefore = player.state.position;
    for (var i = 0; i < 40; i++) {
      if (_hasFrame || gen != _surfaceGen) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (player.state.position > posBefore ||
          _lastPosition > _positionAtAwaitStart) {
        _clearAwaitingFresh();
        _onFirstFrame(player, 'surface-flush-wait');
        _setHasFrame(true);
        return;
      }
    }
  }

  /// Cold open (no remount await): mark when VO has a frame.
  /// Remount await: never mark from position alone — that shows a freeze.
  /// Mode-switch await: mark from position even without VO (Home headless).
  Future<void> _maybeMarkVisibleFrame(Player player, String source) async {
    if (!identical(_player, player) || _hasFrame) return;
    if (_awaitingFreshSince != null) {
      if (_awaitWithoutFlush) {
        if (_lastPosition > _positionAtAwaitStart ||
            player.state.position > _positionAtAwaitStart) {
          _clearAwaitingFresh();
          _onFirstFrame(player, 'mode-switch-$source');
          _setHasFrame(true);
        }
        return;
      }
      unawaited(_ensureFreshSurfaceFrame());
      return;
    }
    if (!await _hasAttachedVo(player)) return;
    _onFirstFrame(player, source);
    _setHasFrame(true);
  }

  @override
  Future<void> initialize() async {
    if (_opened && _player != null) return;
    if (_openInFlight != null) return _openInFlight!;
    final future = _openOnce();
    _openInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_openInFlight, future)) {
        _openInFlight = null;
      }
    }
  }

  Future<void> _openOnce() async {
    if (_player != null) {
      await _tearDown();
    }
    _loggedFirstFrame = false;
    _startupTrimmed = false;
    _timelineAligner.reset();
    _lastPosition = Duration.zero;
    final sinceTearDown = _lastTearDownAt;
    if (sinceTearDown != null) {
      final wait = _reopenCooldown - DateTime.now().difference(sinceTearDown);
      if (wait > Duration.zero) {
        await Future<void>.delayed(wait);
      }
    }
    final profile = RtspStartupProfile();
    _startupProfile = profile;
    final proxy = createRtspSanitizeProxy(profile: profile);
    final url = await proxy.start(VideoConfig.liveRtspUrl);
    profile.mark('proxy.ready');
    _proxy = proxy;
    final epoch = _epoch;
    final player = Player(
      configuration: const PlayerConfiguration(
        protocolWhitelist: [
          'udp',
          'rtp',
          'tcp',
          'tls',
          'data',
          'file',
          'http',
          'https',
          'crypto',
          'rtsp',
          'rtsps',
        ],
        bufferSize: 36 * 1024,
        muted: true,
        logLevel: MPVLogLevel.warn,
      ),
    );
    profile.mark('mpv.player-created');

    if (!kIsWeb) {
      await _applyLiveRtspProperties(player);
    }
    profile.mark('mpv.props-applied');

    // Huawei Mate 10: default soft decode; hwdec A/B via RTSP_HWDEC_AB define.
    final controller = VideoController(
      player,
      configuration: rtspHwdecVideoControllerConfiguration(),
    );
    logRtspHwdecAbProfile();
    _logSub = player.stream.log.listen((log) {
      final text = log.text.toLowerCase();
      if (text.contains('hwdec') ||
          text.contains('mediacodec') ||
          text.contains('software') ||
          log.prefix == 'vd' ||
          log.prefix == 'vo') {
        rtspStartupLog('RTSP mpv[${log.level}/${log.prefix}]: ${log.text}');
      }
    });
    _widthSub = player.stream.width.listen((width) {
      if (epoch != _epoch) return;
      if ((width ?? 0) > 0) {
        unawaited(_maybeMarkVisibleFrame(player, 'width'));
      }
    });
    _positionSub = player.stream.position.listen((pos) {
      if (epoch != _epoch) return;
      if (pos > Duration.zero) {
        unawaited(_maybeMarkVisibleFrame(player, 'position'));
      }
      if (pos > _lastPosition) {
        _lastPosition = pos;
        _lastPositionAdvanceAt = DateTime.now();
        _stallRecoverAttempts = 0;
        _sessionRecoverRequested = false;
        if (kRtspLatencyLab) {
          _displayPath.notePositionAdvance();
          unawaited(_vsyncProbe?.armFromPositionAdvance());
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _displayPath.notePostFrame();
          });
        }
        // Soft mode-switch resume: first advance after settle counts as paint.
        if (_awaitWithoutFlush &&
            _awaitingFreshSince != null &&
            !_hasFrame &&
            pos > _positionAtAwaitStart) {
          _clearAwaitingFresh();
          _onFirstFrame(player, 'mode-switch-resume');
          _setHasFrame(true);
        }
        _onDisplayTick();
      }
    });

    _controller = controller;
    _player = player;
    onVideoState?.call();
    profile.mark('mpv.surface-ready');

    // Do not block open on Android Surface. On this device hwdec stays `no`
    // even after wid-ready; waiting only delayed first frame (cold start).
    // VideoController still attaches the texture asynchronously.
    try {
      profile.mark('mpv.open-start');
      await player.open(Media(url), play: true).timeout(_openTimeout);
      profile.mark('mpv.open-done');
    } catch (error) {
      _player = null;
      _controller = null;
      await _disposePlayer(player);
      await proxy.stop();
      if (identical(_proxy, proxy)) _proxy = null;
      if (identical(_controller, controller)) _controller = null;
      throw StateError('RTSP open failed: $error');
    }
    if (epoch != _epoch) {
      _player = null;
      _controller = null;
      await _disposePlayer(player);
      await proxy.stop();
      if (identical(_proxy, proxy)) _proxy = null;
      if (identical(_controller, controller)) _controller = null;
      return;
    }

    if (!kIsWeb) {
      await _applyLiveRtspProperties(player);
      await _logHwdec(player, tag: 'post-open');
    }

    _opened = true;
    _openedAt = DateTime.now();
    _startLiveEdgeGuard(player);
    _startPipelineLatencyProbe(player);
    _startDisplayPathProbe();
    await _setStreaming(true);
  }

  /// Low-latency mpv profile for Camera-X1 live RTSP on Android.
  Future<void> _applyLiveRtspProperties(Player player) async {
    final native = player.platform as dynamic;
    // Apply named profile first — packs demux/decode latency defaults.
    try {
      await native.setProperty('profile', 'low-latency');
    } catch (_) {}
    final props = <String, String>{
      'rtsp-transport': VideoConfig.rtspTransport,
      'network-timeout': '30',
      'cache': 'no',
      'cache-on-disk': 'no',
      'cache-secs': '0',
      'cache-pause': 'no',
      'demuxer-max-bytes': '36864',
      'demuxer-max-back-bytes': '0',
      'demuxer-readahead-secs': '0',
      'stream-buffer-size': '4096',
      'untimed': 'yes',
      'video-latency-hacks': 'yes',
      'video-timing-offset': '0',
      'opengl-swapinterval': '0',
      'video-sync': 'desync',
      'framedrop': 'decoder+vo',
      'hwdec': rtspHwdecMpvProperty,
      'vd-lavc-threads': '1',
      'vd-lavc-o': 'flags=low_delay',
      'interpolation': 'no',
      'aid': 'no',
      // Avoid lavf "analyze stream" stall before the first decoded frame.
      'demuxer-lavf-analyzeduration': '0',
      'demuxer-lavf-probe-info': 'no',
      'demuxer-lavf-o':
          'rtsp_transport=tcp,allowed_media_types=video,reorder_queue_size=0,'
          'rtpflags=skip_rtcp,fflags=nobuffer+discardcorrupt+fastseek,'
          'flags=low_delay,probesize=32,analyzeduration=0,max_delay=0',
    };
    for (final entry in props.entries) {
      try {
        await native.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
  }

  void _startLiveEdgeGuard(Player player) {
    _liveEdgeTimer?.cancel();
    _lastDropBuffers = null;
    _lastPositionAdvanceAt = DateTime.now();
    _lastRecvSecSeen = 0;
    _liveEdgeTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      // Home warm has no Video yet — retry trim once VO attaches on Record.
      if (_loggedFirstFrame && !_startupTrimmed) {
        unawaited(_trimStartupBuffer(player));
      }
      unawaited(_syncLiveEdge(player));
    });
  }

  /// Steady-state pipeline lag: latest RTP at proxy vs mpv display position.
  void _startPipelineLatencyProbe(Player player) {
    _latencyTimer?.cancel();
    if (!kRtspStartupProfile) return;
    _latencyTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_logPipelineLatency(player));
    });
  }

  void _startDisplayPathProbe() {
    if (!kRtspLatencyLab) return;
    _displayPath.reset();
    if (!_displayProbeRegistered) {
      SchedulerBinding.instance.addPersistentFrameCallback(_onDisplayProbeFrame);
      _displayProbeRegistered = true;
    }
    _displayProbeActive = true;
    _vsyncProbe ??= VsyncLatencyProbe(_displayPath);
    unawaited(_vsyncProbe!.start());
  }

  void _stopDisplayPathProbe() {
    _displayProbeActive = false;
    unawaited(_vsyncProbe?.stop());
  }

  Future<void> _logHwdec(Player player, {required String tag}) async {
    if (!kRtspStartupProfile) return;
    try {
      final native = player.platform as dynamic;
      final hwdec = await native.getProperty('hwdec-current');
      rtspStartupLog('RTSP hwdec ($tag): $hwdec');
    } catch (_) {}
  }

  void _onDisplayTick() {
    final sample = _proxy?.takePixelLatencySample();
    if (sample == null || !kRtspStartupProfile) return;
    // Throttle: one line per IDR or when frame→pixel is large (suspect lag).
    if (sample.idrToPixelMs != null) {
      rtspStartupLog('RTSP idr→pixel: ${sample.idrToPixelMs}ms');
    } else if (sample.frameToPixelMs != null && sample.frameToPixelMs! >= 80) {
      rtspStartupLog('RTSP frame→pixel: ${sample.frameToPixelMs}ms');
    }
  }

  Future<void> _logPipelineLatency(Player player) async {
    if (!_opened || !identical(_player, player)) return;
    final proxy = _proxy;
    if (proxy == null) return;
    final displaySec = player.state.position.inMicroseconds / 1e6;
    final recvSec = proxy.latestMediaSec;
    _timelineAligner.observe(recvSec, displaySec);
    final backlogMs = _timelineAligner.backlogMs(recvSec, displaySec);
    final drift = proxy.rtpDriftMs;
    final framePixel = proxy.lastFrameToPixelMs;
    final idrPixel = proxy.lastIdrToPixelMs;
    final gopWall = proxy.lastGopWallMs;
    final spliceF = proxy.spliceQueueFrames;
    final spliceB = proxy.spliceQueueBytes;
    if (spliceF > _maxSpliceFrames) _maxSpliceFrames = spliceF;
    if (spliceB > _maxSpliceBytes) _maxSpliceBytes = spliceB;

    final buf = StringBuffer(
      'RTSP latency: recv=${recvSec.toStringAsFixed(2)}s '
      'display=${displaySec.toStringAsFixed(2)}s '
      'backlog=${backlogMs}ms '
      'drift=${drift.toStringAsFixed(0)}ms '
      'splice=${spliceF}f/${spliceB}B '
      'maxSplice=${_maxSpliceFrames}f/${_maxSpliceBytes}B '
      'hwdec_ab=${rtspHwdecAbLabel}',
    );
    if (framePixel != null) {
      buf.write(' frame→pixel=${framePixel}ms');
    }
    if (idrPixel != null) {
      buf.write(' idr→pixel=${idrPixel}ms');
    }
    if (gopWall != null) {
      buf.write(' gop=${gopWall}ms');
    }
    final ingressLag = proxy.lastIngressLagMs;
    final ingressEma = proxy.ingressLagEmaMs;
    if (ingressLag != null) {
      buf.write(' ingress_lag=${ingressLag}ms');
    }
    if (ingressEma != null) {
      buf.write(' ingress_ema=${ingressEma}ms');
    }
    if (proxy.maxIngressLagMs > 0) {
      buf.write(' ingress_max=${proxy.maxIngressLagMs}ms');
    }
    final posVsync = _displayPath.lastPosToVsyncMs;
    final posVsyncEma = _displayPath.emaPosToVsyncMs;
    if (posVsync != null) {
      buf.write(' pos→vsync=${posVsync}ms');
    }
    if (posVsyncEma != null) {
      buf.write(' pos→vsync_ema=${posVsyncEma}ms');
    }
    if (_displayPath.posToVsyncSamples > 0) {
      buf.write(' pos→vsync_n=${_displayPath.posToVsyncSamples}');
    }
    if (_displayPath.posToFrameSamples > 0) {
      buf.write(' pos→frame_n=${_displayPath.posToFrameSamples}');
    }
    final posFrameEma = _displayPath.emaPosToFrameMs;
    if (posFrameEma != null) {
      buf.write(' pos→frame_ema=${posFrameEma}ms');
    }
    if (posVsyncEma != null && ingressEma != null && framePixel != null) {
      final instrumented = ingressEma + framePixel + posVsyncEma;
      buf.write(' path_sum≈${instrumented}ms');
    }
    final posFrame = _displayPath.lastPosToFrameMs;
    if (posFrame != null) {
      buf.write(' pos→frame=${posFrame}ms');
    }
    try {
      final native = player.platform as dynamic;
      final demuxCache = await native.getProperty('demuxer-cache-duration');
      final hwdec = await native.getProperty('hwdec-current');
      final vo = await native.getProperty('current-vo');
      final decoder = await native.getProperty('video-codec');
      final voDrop = await native.getProperty('frame-drop-count');
      final decDrop = await native.getProperty('decoder-frame-drop-count');
      buf.write(
        ' demux-cache=$demuxCache hwdec=$hwdec vo=$vo '
        'decoder=$decoder vo-drop=$voDrop dec-drop=$decDrop',
      );
    } catch (_) {}
    rtspStartupLog(buf.toString());
  }

  void _onFirstFrame(Player player, String source) {
    if (_loggedFirstFrame) return;
    _loggedFirstFrame = true;
    _startupProfile?.mark('frame.first-$source');
    unawaited(_trimStartupBuffer(player));
  }

  Future<bool> _hasAttachedVo(Player player) async {
    try {
      final native = player.platform as dynamic;
      final vo = '${await native.getProperty('current-vo')}'.trim();
      return vo.isNotEmpty && vo != 'null';
    } catch (_) {
      return false;
    }
  }

  /// Flush mpv FIFO once a real VO is attached — never while Home warms
  /// headless (`current-vo=null`): that path MediaCodec-configures 0×0 and
  /// leaves the picture frozen after drop-buffers.
  Future<void> _trimStartupBuffer(Player player) async {
    if (_startupTrimmed || !identical(_player, player)) return;
    try {
      if (!await _hasAttachedVo(player)) {
        rtspStartupLog('RTSP defer startup-trim (no vo yet)');
        return;
      }
      _startupTrimmed = true;
      _startupTrimmedAt = DateTime.now();
      final native = player.platform as dynamic;
      await native.command(['drop-buffers']);
      _proxy?.resetRtpClockAnchor();
      _proxy?.resetPipelineFrameCounts();
      _timelineAligner.reset();
      _lastPosition = Duration.zero;
      // Do not fake health — wait for a real position tick after trim.
      _lastPositionAdvanceAt = null;
      _startupProfile?.mark('frame.startup-trim');
      if (!kIsWeb) {
        await _applyLiveRtspProperties(player);
        await _logHwdec(player, tag: 'post-trim');
      }
    } catch (_) {}
    if (_startupTrimmed) {
      _startupProfile?.summarize(trigger: 'first-frame');
    }
  }

  Future<void> _syncLiveEdge(Player player) async {
    if (!_opened || !identical(_player, player)) return;
    if (_liveEdgeSuppressedUntil != null &&
        DateTime.now().isBefore(_liveEdgeSuppressedUntil!)) {
      return;
    }
    // Hard block across Adjust:Exit — even if hasFrame blips true while display
    // is frozen, drop-buffers here zeros display on Camera-X1.
    if (_pausedForModeSwitch || _awaitWithoutFlush) return;
    final proxy = _proxy;
    if (proxy == null) return;
    try {
      if (!await _hasAttachedVo(player)) return;
      // Re-check after await — pause may have started mid-flight.
      if (_pausedForModeSwitch || _awaitWithoutFlush) return;

      final now = DateTime.now();
      final last = _lastDropBuffers;
      if (last != null && now.difference(last) < _liveEdgeCooldown) {
        return;
      }

      final recvSec = proxy.latestMediaSec;
      final recvAdvancing = recvSec > _lastRecvSecSeen + 0.05;
      if (recvSec > _lastRecvSecSeen) {
        _lastRecvSecSeen = recvSec;
      }

      final pos = player.state.position;
      final advancedAt = _lastPositionAdvanceAt;
      final displayStalled = _hasFrame &&
          recvAdvancing &&
          (advancedAt == null ||
              now.difference(advancedAt) >= _displayStall);

      final drift = proxy.rtpDriftMs;
      final driftChase = drift >= _liveEdgeDriftMs &&
          drift <= 2000 &&
          pos > Duration.zero;

      if (!displayStalled && !driftChase) return;

      // After camera state_change, drop-buffers leaves display=0 while splice
      // fills — escalate to graceful TEARDOWN+reopen (host recoverPreview).
      // Never escalate while paused for Adjust:Exit mode switch.
      if (displayStalled && !_pausedForModeSwitch) {
        final spliceHeavy = proxy.spliceQueueFrames >= 30;
        _stallRecoverAttempts++;
        if (spliceHeavy || _stallRecoverAttempts >= 2) {
          if (_sessionRecoverRequested) return;
          _sessionRecoverRequested = true;
          rtspDriftLog(
            'RTSP stall-recover: escalate reopen '
            '(attempts=$_stallRecoverAttempts splice=${proxy.spliceQueueFrames})',
          );
          onNeedsSessionRecover?.call();
          return;
        }
      }

      _lastDropBuffers = now;
      final native = player.platform as dynamic;
      await native.command(['drop-buffers']);
      proxy.resetRtpClockAnchor();
      proxy.resetPipelineFrameCounts();
      _timelineAligner.reset();
      _lastPosition = Duration.zero;
      _lastPositionAdvanceAt = null;
      _lastRecvSecSeen = 0;
      rtspDriftLog(
        displayStalled
            ? 'RTSP stall-recover: drop-buffers (display stuck, rtp moving)'
            : 'RTSP live-edge: drop-buffers drift=${drift.toStringAsFixed(0)}ms',
      );
    } catch (_) {}
  }

  /// Layer ① — steady-state single `drop-buffers`. Suppresses auto live-edge
  /// for 15s so stopwatch before/after is not confounded.
  Future<void> runManualMpvFlush() async {
    if (!kRtspLatencyLab) return;
    final player = _player;
    final proxy = _proxy;
    if (!_opened || player == null || proxy == null) {
      rtspLabLog('flush_mpv: SKIP (session not open)');
      return;
    }
    if (!_startupTrimmed) {
      rtspLabLog('flush_mpv: WARN startup-trim not done — wait for steady state');
    }
    _liveEdgeSuppressedUntil =
        DateTime.now().add(const Duration(seconds: 15));
    await _emitLatencySnapshot(player, tag: 'PRE-FLUSH');
    if (!await _hasAttachedVo(player)) {
      rtspLabLog('flush_mpv: SKIP (no vo attached)');
      return;
    }
    try {
      final native = player.platform as dynamic;
      await native.command(['drop-buffers']);
      proxy.resetRtpClockAnchor();
      proxy.resetPipelineFrameCounts();
      _timelineAligner.reset();
      _lastPosition = Duration.zero;
      _lastPositionAdvanceAt = null;
      _lastRecvSecSeen = 0;
      _lastDropBuffers = DateTime.now();
      rtspLabLog('flush_mpv: drop-buffers sent — measure stopwatch NOW');
      final ticked = await _waitForNextPositionTick(player);
      rtspLabLog(
        'flush_mpv: post-flush position tick=${ticked ? 'yes' : 'timeout'}',
      );
      await _emitLatencySnapshot(player, tag: 'POST-FLUSH');
    } catch (error) {
      rtspLabLog('flush_mpv: FAILED $error');
    }
  }

  /// JSON snapshot for log / adb `snapshot` command.
  Future<Map<String, dynamic>> collectLatencySnapshot({bool brief = false}) async {
    final player = _player;
    final proxy = _proxy;
    if (!_opened || player == null || proxy == null) {
      return {'ok': false, 'error': 'not_open'};
    }
    return _buildLatencySnapshot(player, brief: brief);
  }

  Future<Map<String, dynamic>> _buildLatencySnapshot(
    Player player, {
    required bool brief,
  }) async {
    final proxy = _proxy!;
    final displaySec = player.state.position.inMicroseconds / 1e6;
    final recvSec = proxy.latestMediaSec;
    _timelineAligner.observe(recvSec, displaySec);
    final snap = <String, dynamic>{
      'ok': true,
      'hwdec_ab': rtspHwdecAbLabel,
      'startup_trimmed': _startupTrimmed,
      'recv_sec': recvSec,
      'display_sec': displaySec,
      'backlog_ms': _timelineAligner.backlogMs(recvSec, displaySec),
      'drift_ms': proxy.rtpDriftMs,
      'splice_f': proxy.spliceQueueFrames,
      'splice_b': proxy.spliceQueueBytes,
      'max_splice_f': _maxSpliceFrames,
      'max_splice_b': _maxSpliceBytes,
      'frame_to_pixel_ms': proxy.lastFrameToPixelMs,
      'idr_to_pixel_ms': proxy.lastIdrToPixelMs,
      'ingress_lag_ms': proxy.lastIngressLagMs,
      'ingress_ema_ms': proxy.ingressLagEmaMs,
      'ingress_max_ms': proxy.maxIngressLagMs,
      'pos_to_vsync_ms': _displayPath.lastPosToVsyncMs,
      'pos_to_vsync_ema_ms': _displayPath.emaPosToVsyncMs,
      'pos_to_vsync_n': _displayPath.posToVsyncSamples,
      'pos_to_frame_ema_ms': _displayPath.emaPosToFrameMs,
      'pos_to_frame_n': _displayPath.posToFrameSamples,
      'pos_to_post_ms': _displayPath.lastPosToPostMs,
      'tcp_camera_kb': rtspTcpRcvBufBytes(cameraSide: true) ~/ 1024,
      'tcp_client_kb': rtspTcpRcvBufBytes(cameraSide: false) ~/ 1024,
    };
    if (_startupTrimmedAt != null) {
      snap['sec_since_trim'] =
          DateTime.now().difference(_startupTrimmedAt!).inSeconds;
    }
    if (!brief) {
      try {
        final native = player.platform as dynamic;
        snap['demux_cache'] =
            '${await native.getProperty('demuxer-cache-duration')}';
        snap['demux_cache_state'] =
            '${await native.getProperty('demuxer-cache-state')}';
        snap['hwdec'] = '${await native.getProperty('hwdec-current')}';
        snap['vo'] = '${await native.getProperty('current-vo')}';
        snap['decoder'] = '${await native.getProperty('video-codec')}';
        snap['vo_drop'] = '${await native.getProperty('frame-drop-count')}';
        snap['dec_drop'] =
            '${await native.getProperty('decoder-frame-drop-count')}';
      } catch (_) {}
    }
    return snap;
  }

  Future<void> _emitLatencySnapshot(Player player, {required String tag}) async {
    final snap = await _buildLatencySnapshot(player, brief: false);
    rtspLabLog('$tag ${snap.entries.map((e) => '${e.key}=${e.value}').join(' ')}');
  }

  Future<bool> _waitForNextPositionTick(
    Player player, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final startPos = player.state.position;
    final completer = Completer<bool>();
    late StreamSubscription<Duration> sub;
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) completer.complete(false);
    });
    sub = player.stream.position.listen((pos) {
      if (pos > startPos && !completer.isCompleted) {
        completer.complete(true);
      }
    });
    final ok = await completer.future;
    await sub.cancel();
    timer.cancel();
    return ok;
  }

  Future<void> _tearDown() async {
    _epoch++;
    _lastTearDownAt = DateTime.now();
    _opened = false;
    _openedAt = null;
    _liveEdgeTimer?.cancel();
    _liveEdgeTimer = null;
    _latencyTimer?.cancel();
    _latencyTimer = null;
    _stopDisplayPathProbe();
    _displayPath.reset();
    _lastDropBuffers = null;
    _lastPositionAdvanceAt = null;
    _awaitingFreshSince = null;
    _awaitWithoutFlush = false;
    _awaitEscalateTimer?.cancel();
    _awaitEscalateTimer = null;
    _surfaceFlushGen = -1;
    _lastRecvSecSeen = 0;
    _stallRecoverAttempts = 0;
    _sessionRecoverRequested = false;
    _pausedForModeSwitch = false;
    _startupTrimmed = false;
    _loggedFirstFrame = false;
    _timelineAligner.reset();
    _lastPosition = Duration.zero;
    _liveEdgeSuppressedUntil = null;
    _maxSpliceFrames = 0;
    _maxSpliceBytes = 0;
    _startupTrimmedAt = null;
    _startupProfile = null;
    await _widthSub?.cancel();
    _widthSub = null;
    await _positionSub?.cancel();
    _positionSub = null;
    await _logSub?.cancel();
    _logSub = null;
    _setHasFrame(false);
    final player = _player;
    _player = null;
    _controller = null;
    if (player != null) {
      await _setStreaming(false);
      await _disposePlayer(player);
    }
    final proxy = _proxy;
    _proxy = null;
    if (proxy != null) {
      try {
        await proxy.stop();
      } catch (_) {}
    }
  }

  Future<void> _setStreaming(bool active) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _wifi.invokeMethod<void>('setStreaming', active);
    } catch (_) {}
  }

  @override
  Future<void> play() async {
    if (_opened && _player != null) {
      if (_pausedForModeSwitch) {
        await resumeAfterCameraModeSwitch();
      }
      return;
    }
    await initialize();
  }

  @override
  Future<void> pause() async {
    // Prefer [pauseForCameraModeSwitch] for Adjust:Exit. Generic pause is a
    // no-op for steady live RTSP (would hold :554 without RTP).
  }

  /// Suspend live-edge / stall recover during camera Adjust:Exit mode switch.
  /// Keep mpv playing and :554 / proxy TCP open — do **not** `player.pause()`
  /// or `drop-buffers` (both leave display=0 across the RTP gap on this camera).
  @override
  Future<void> pauseForCameraModeSwitch() async {
    if (!_opened || _player == null) return;
    _pausedForModeSwitch = true;
    _setHasFrame(false);
    _lastPositionAdvanceAt = null;
    _liveEdgeTimer?.cancel();
    _liveEdgeTimer = null;
    _latencyTimer?.cancel();
    _latencyTimer = null;
    _awaitEscalateTimer?.cancel();
    _awaitEscalateTimer = null;
    rtspStartupLog('RTSP soft-pause for camera mode switch (session kept)');
    onVideoState?.call();
  }

  @override
  bool get isPausedForModeSwitch => _pausedForModeSwitch;

  /// Host clears soft-pause then [CameraLiveManager.recoverPreview].
  /// Do not restart live-edge on the frozen session.
  @override
  Future<void> resumeAfterCameraModeSwitch() async {
    _pausedForModeSwitch = false;
    _awaitWithoutFlush = false;
    _awaitEscalateTimer?.cancel();
    _awaitEscalateTimer = null;
    _awaitingFreshSince = null;
    rtspStartupLog('RTSP mode-switch pause cleared (host reopens)');
    onVideoState?.call();
  }

  @override
  Future<void> dispose() async {
    final opening = _openInFlight;
    if (opening != null) {
      try {
        await opening;
      } catch (_) {}
    }
    await _tearDown();
  }

  Future<void> _disposePlayer(Player player) async {
    try {
      await player.stop().timeout(_stopTimeout);
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 400));
    try {
      await player.dispose().timeout(_disposeTimeout);
    } catch (_) {}
  }

  @override
  Future<void> releaseRemoteSource() async {}

  @override
  Widget buildView() {
    final controller = _controller;
    if (controller == null) {
      // Corner radius is owned by LivePreviewWidget / page chrome — not here.
      return const ColoredBox(
        color: AppColors.preview,
        child: Center(
          child: CircularProgressIndicator(color: AppColors.accent),
        ),
      );
    }

    if (_awaitingFreshSince != null && !_hasFrame) {
      unawaited(_ensureFreshSurfaceFrame());
    }

    // No ClipRRect here — Record/Window pass borderRadius: 0; LivePreview
    // clips when a page wants rounded corners.
    return ColoredBox(
      color: AppColors.preview,
      child: Video(
        key: ValueKey<int>(_surfaceGen),
        controller: controller,
        controls: NoVideoControls,
        fit: BoxFit.contain,
        pauseUponEnteringBackgroundMode: false,
        wakelock: true,
        subtitleViewConfiguration: const SubtitleViewConfiguration(
          visible: false,
        ),
      ),
    );
  }
}

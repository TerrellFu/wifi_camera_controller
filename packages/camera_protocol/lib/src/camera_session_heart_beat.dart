import 'dart:async';

import 'camera_protocol_config.dart';
import 'camera_tcp_client.dart';

/// Periodic TCP `Heart_Beat:<timeoutMs>` while a session is active.
///
/// Detection uses both:
/// 1. Each beat's ACK / hard timeout
/// 2. A watchdog: if no successful ACK for ~[timeoutMs]+2s (including when a
///    send is stuck behind a hung TCP write / long exclusive op), declare lost
class CameraSessionHeartBeat {
  CameraSessionHeartBeat(
    this._tcp, {
    required this.onLost,
    this.sendEveryMs = CameraProtocolConfig.heartBeatSendEveryMs,
    this.timeoutMs = CameraProtocolConfig.heartBeatTimeoutMs,
  });

  final CameraTcpClient _tcp;
  final Future<void> Function(Object error) onLost;
  final int sendEveryMs;
  final int timeoutMs;

  Timer? _sendTimer;
  Timer? _watchdog;
  bool _inFlight = false;
  bool _handlingLost = false;
  DateTime? _lastSuccessAt;

  bool get isRunning =>
      _sendTimer != null && _sendTimer!.isActive;

  /// Max wait for one Heart_Beat ACK (must be < camera [timeoutMs]).
  static const _ackWait = Duration(seconds: 3);

  /// No successful beat for this long → session lost (covers hung writes).
  Duration get _staleAfter =>
      Duration(milliseconds: timeoutMs + 2000);

  void start() {
    stop();
    _lastSuccessAt = DateTime.now();
    print(
      'Heart_Beat: start (every ${sendEveryMs}ms, '
      'ACK wait ${_ackWait.inSeconds}s, '
      'watchdog ${_staleAfter.inMilliseconds}ms, '
      'camera timeout ${timeoutMs}ms)',
    );
    // Defer the first beat so START_SESSION / post-connect work can finish
    // without competing on the single command socket.
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (!isRunning) return;
      unawaited(_tick());
    });
    _sendTimer = Timer.periodic(
      Duration(milliseconds: sendEveryMs),
      (_) => unawaited(_tick()),
    );
    _watchdog = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _onWatchdog(),
    );
  }

  void stop() {
    _sendTimer?.cancel();
    _sendTimer = null;
    _watchdog?.cancel();
    _watchdog = null;
    _inFlight = false;
    _lastSuccessAt = null;
  }

  void _onWatchdog() {
    if (_handlingLost) return;
    final last = _lastSuccessAt;
    if (last == null) return;

    // Owner already cleared the session (disconnect) — stop quietly.
    if (!_tcp.isConnected && _tcp.sessionToken == null) {
      stop();
      return;
    }

    final age = DateTime.now().difference(last);
    if (age < _staleAfter) return;

    print(
      'Heart_Beat watchdog: no success for ${age.inMilliseconds}ms '
      '(limit ${_staleAfter.inMilliseconds}ms) — force drop',
    );
    _tcp.forceDropLink('heartbeat_watchdog');
    unawaited(
      _declareLost(
        TimeoutException(
          'Heart_Beat watchdog stale ${age.inMilliseconds}ms',
          _staleAfter,
        ),
      ),
    );
  }

  Future<void> _tick() async {
    if (_inFlight || _handlingLost) return;
    if (!_tcp.isConnected || _tcp.sessionToken == null) {
      // Peer/session gone without a clean Heart_Beat failure — still notify.
      if (!_handlingLost && _lastSuccessAt != null) {
        print('Heart_Beat: link/session missing mid-run — declare lost');
        await _declareLost(StateError('TCP session missing during Heart_Beat'));
      } else {
        stop();
      }
      return;
    }

    _inFlight = true;
    try {
      await _tcp
          .sendHeartBeat(intervalMs: timeoutMs)
          .timeout(_ackWait);
      _lastSuccessAt = DateTime.now();
    } on TimeoutException catch (error) {
      print('Heart_Beat ACK timeout — destroying TCP link');
      _tcp.forceDropLink('heartbeat_ack_timeout');
      await _declareLost(error);
    } catch (error) {
      print('Heart_Beat failed — session lost: $error');
      _tcp.forceDropLink('heartbeat_error');
      await _declareLost(error);
    } finally {
      _inFlight = false;
    }
  }

  Future<void> _declareLost(Object error) async {
    if (_handlingLost) return;
    _handlingLost = true;
    stop();
    try {
      await onLost(error);
    } finally {
      _handlingLost = false;
    }
  }
}

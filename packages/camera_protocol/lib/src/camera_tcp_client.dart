import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'camera_protocol_config.dart';

/// TCP JSON client for Camera-X1 command port (no length header).
///
/// Multiplexes command responses and async notifications on one socket.
class CameraTcpClient {
  Socket? _socket;
  StreamSubscription<List<int>>? _socketSub;
  int? _sessionToken;
  /// Local Wi‑Fi client IP on the camera subnet (e.g. 192.168.42.6).
  String? _localClientIp;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  Completer<void>? _dataSignal;

  /// Bumped on every teardown so in-flight connect / :8787 pulls abort and
  /// destroy any socket accepted after the link was already cleared.
  int _linkEpoch = 0;

  /// Serialize connect/disconnect (not command writes — see [_writeChain]).
  Future<void> _lifecycleChain = Future<void>.value();

  /// Every Socket this client created (command + :8787). Teardown destroys all.
  final Set<Socket> _ownedSockets = <Socket>{};

  /// Outbound data sockets to camera :8787 (thumb / file pull).
  final Set<Socket> _dataSockets = <Socket>{};

  /// Serialize all TCP writes — concurrent Bridge HTTP handlers otherwise
  /// interleave JSON bytes on the socket (camera parse crash).
  Future<void> _writeChain = Future<void>.value();

  final StreamController<Map<String, dynamic>> _notifications =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Unsolicited camera JSON (notifications) — not command replies.
  Stream<Map<String, dynamic>> get notifications => _notifications.stream;

  /// Last `state_change` param from the camera (`idle`, `prerecording`, …).
  String? _operatingState;
  String? get operatingState => _operatingState;

  /// Last `battery_change` level (0–5), if any.
  int? _lastBatteryLevel;
  int? get lastBatteryLevel => _lastBatteryLevel;

  /// Most recent async notification `type` (for wait helpers that race with send).
  String? _lastNotificationType;
  DateTime? _lastNotificationAt;
  Map<String, dynamic>? _lastNotificationMap;

  /// Seed / clear tracked state (e.g. after connect → assume prerecording).
  void setOperatingState(String? state) {
    final next = state?.trim();
    _operatingState = (next == null || next.isEmpty) ? null : next;
    print('Camera operating state set → ${_operatingState ?? "(cleared)"}');
  }

  bool get isConnected => _socket != null;
  int? get sessionToken => _sessionToken;
  String? get localClientIp => _localClientIp;

  /// Fired once when the TCP link drops while a session token was still set
  /// (peer close / error). Intentional [disconnect] clears the token first so
  /// this does not fire.
  void Function()? onLinkLost;

  Future<T> _runLifecycle<T>(Future<T> Function() action) {
    final run = _lifecycleChain.then((_) => action());
    _lifecycleChain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  void _trackOwned(Socket socket) {
    _ownedSockets.add(socket);
  }

  Future<void> connect(String host, int port, {String? sourceIpHint}) {
    return _runLifecycle(() => _connectBody(host, port, sourceIpHint: sourceIpHint));
  }

  Future<void> _connectBody(
    String host,
    int port, {
    String? sourceIpHint,
  }) async {
    await _disconnectBody(sendStopSession: false);
    // Slightly longer gap after close — Windows post-flap stacks need it.
    await Future<void>.delayed(const Duration(milliseconds: 500));

    final epoch = _linkEpoch;
    print('TCP Connecting:');
    print('$host:$port');

    // DHCP can lag behind Wi‑Fi association — retry source bind briefly.
    InternetAddress? source;
    for (var i = 0; i < 8; i++) {
      if (_linkEpoch != epoch) {
        throw StateError('TCP connect aborted (link torn down while resolving)');
      }
      source = await _resolveSourceAddress(host, sourceIpHint: sourceIpHint);
      if (source != null) break;
      print('No camera-subnet client IP yet — retry ${i + 1}/8');
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    // Keep the intentional bind IP — Windows often mis-reports socket.address
    // as the camera/gateway (192.168.42.1), which would break msg_id 261.
    _localClientIp = source?.address;

    if (_linkEpoch != epoch) {
      throw StateError('TCP connect aborted (link torn down before Socket.connect)');
    }

    final sock = await Socket.connect(
      host,
      port,
      sourceAddress: source,
      timeout: const Duration(seconds: 8),
    );
    _trackOwned(sock);
    print(
      'TCP socket OPEN command '
      'local=${sock.address.address}:${sock.port} '
      '-> ${sock.remoteAddress.address}:$port epoch=$epoch',
    );

    // Concurrent disconnect/forceDrop during connect — never adopt this FD.
    if (_linkEpoch != epoch) {
      print('TCP connect: discarding socket accepted after teardown');
      await _closeOwnedSocket(sock, graceful: false);
      throw StateError(
        'TCP connect aborted (closed_after_accept_during_teardown)',
      );
    }

    // Any failure after accept must close [sock] — otherwise camera keeps a
    // half-open peer and later disconnect() may see `_socket == null` already.
    try {
      // Attach listeners BEFORE any await/logging so an immediate peer RST is
      // observed. Otherwise START_SESSION is never written and the App maps the
      // later failure to "Camera link interrupted".
      final prev = _socket;
      _socket = sock;
      if (prev != null && !identical(prev, sock)) {
        print('TCP connect: closing replaced previous command socket');
        await _closeOwnedSocket(prev, graceful: false);
      }
      _buffer.clear();
      _writeChain = Future<void>.value();
      try {
        sock.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      await _socketSub?.cancel();
      _socketSub = sock.listen(
        (List<int> data) {
          if (!identical(_socket, sock)) {
            // Stale after reconnect/forceDrop — ensure FD is gone.
            unawaited(_closeOwnedSocket(sock, graceful: false));
            return;
          }
          _buffer.add(data);
          _drainNotificationsOnly();
          final signal = _dataSignal;
          if (signal != null && !signal.isCompleted) {
            signal.complete();
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!identical(_socket, sock)) {
            print('TCP error ignored (stale socket): $error');
            unawaited(_closeOwnedSocket(sock, graceful: false));
            return;
          }
          print('TCP error: $error');
          _handleUnexpectedLinkDrop('tcp_error');
        },
        onDone: () {
          if (!identical(_socket, sock)) {
            print('TCP closed ignored (stale socket)');
            unawaited(_closeOwnedSocket(sock, graceful: false));
            return;
          }
          print('TCP closed by peer');
          _handleUnexpectedLinkDrop('tcp_closed');
        },
        cancelOnError: true,
      );

      // Let a same-tick / near-immediate peer RST deliver onDone before we
      // claim the link is up and write START_SESSION.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_linkEpoch != epoch || !identical(_socket, sock)) {
        throw StateError(
          'TCP link dropped (closed_immediately_after_accept) — '
          'peer closed :$port before START_SESSION',
        );
      }

      final bound = sock.address.address;
      print(
        'TCP Connected: reported-local $bound:${sock.port} '
        '-> peer $host:$port (clientInfoIp=$_localClientIp)',
      );
      if (_localClientIp == null ||
          _localClientIp!.isEmpty ||
          _localClientIp == host ||
          _localClientIp == CameraProtocolConfig.commandIp) {
        if (bound.isNotEmpty &&
            bound != '0.0.0.0' &&
            bound != host &&
            bound != CameraProtocolConfig.commandIp) {
          _localClientIp = bound;
        }
      } else if (bound == host || bound == CameraProtocolConfig.commandIp) {
        print(
          'WARNING: socket.address is $bound (camera) — '
          'keeping client IP $_localClientIp for msg_id 261',
        );
      }
    } catch (e) {
      if (identical(_socket, sock)) {
        _socket = null;
        _localClientIp = null;
      }
      await _socketSub?.cancel();
      _socketSub = null;
      await _closeOwnedSocket(sock, graceful: false);
      rethrow;
    }
  }

  /// Close + destroy. Prefer graceful [Socket.close] on intentional disconnect
  /// so the camera sees FIN; use destroy-only when the peer already RST'd.
  Future<void> _closeOwnedSocket(
    Socket? socket, {
    required bool graceful,
  }) async {
    if (socket == null) return;
    _ownedSockets.remove(socket);
    _dataSockets.remove(socket);
    var label = 'socket';
    try {
      label =
          'local=${socket.address.address}:${socket.port}->'
          '${socket.remoteAddress.address}:${socket.remotePort}';
    } catch (_) {}
    print('TCP socket CLOSE ($label) graceful=$graceful');
    if (graceful) {
      try {
        await socket.close().timeout(const Duration(milliseconds: 400));
      } catch (_) {}
    }
    try {
      socket.destroy();
    } catch (_) {}
  }

  Future<void> _closeAllOwnedSockets({required bool graceful}) async {
    final open = List<Socket>.from(_ownedSockets);
    _ownedSockets.clear();
    _dataSockets.clear();
    if (open.isEmpty) {
      print('TCP socket CLOSE-ALL: none owned');
      return;
    }
    print('TCP socket CLOSE-ALL count=${open.length} graceful=$graceful');
    for (final s in open) {
      await _closeOwnedSocket(s, graceful: graceful);
    }
  }

  void _destroyAllOwnedSocketsSync() {
    if (_ownedSockets.isEmpty) {
      _dataSockets.clear();
      print('TCP socket DESTROY-ALL: none owned');
      return;
    }
    final open = List<Socket>.from(_ownedSockets);
    _ownedSockets.clear();
    _dataSockets.clear();
    print('TCP socket DESTROY-ALL count=${open.length}');
    for (final s in open) {
      var label = 'socket';
      try {
        label =
            'local=${s.address.address}:${s.port}->'
            '${s.remoteAddress.address}:${s.remotePort}';
      } catch (_) {}
      print('TCP socket DESTROY ($label)');
      try {
        s.destroy();
      } catch (_) {}
    }
  }

  void _handleUnexpectedLinkDrop(String reason) {
    final hadSession = _sessionToken != null;
    // Must close/destroy — only nulling `_socket` leaks the FD and skips
    // a local close. Later disconnect() sees null and does nothing.
    _linkEpoch++;
    final socket = _socket;
    _socket = null;
    _sessionToken = null;
    _localClientIp = null;
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    // Destroy everything we own (command + any :8787 still in flight).
    if (socket != null) {
      _ownedSockets.add(socket);
    }
    _destroyAllOwnedSocketsSync();
    final signal = _dataSignal;
    if (signal != null && !signal.isCompleted) {
      signal.completeError(StateError('TCP link dropped ($reason)'));
    }
    _writeChain = Future<void>.value();
    if (hadSession) {
      print('TCP session dropped ($reason) — notifying owner');
      scheduleMicrotask(() => onLinkLost?.call());
    }
  }

  /// Bind to this PC's client IP on the camera subnet (e.g. 192.168.42.6),
  /// never to the camera/gateway IP itself.
  Future<InternetAddress?> _resolveSourceAddress(
    String host, {
    String? sourceIpHint,
  }) async {
    final subnetPrefix = _subnetPrefix(host);
    final hint = sourceIpHint?.trim();
    if (hint != null &&
        hint.isNotEmpty &&
        hint.startsWith(subnetPrefix) &&
        hint != host) {
      print('Binding source (native hint): $hint');
      return InternetAddress(hint);
    }

    final locals = await _listLocalIpv4();

    final conflict = locals.where((e) => e.address == host).toList();
    if (conflict.isNotEmpty) {
      final names = conflict.map((e) => e.interfaceName).join(', ');
      throw StateError(
        'IP conflict: this PC also owns $host on [$names]. '
        'Use DHCP client address (e.g. $subnetPrefix'
        'x), not the camera IP.',
      );
    }

    for (final entry in locals) {
      if (entry.address.startsWith(subnetPrefix) && entry.address != host) {
        print('Binding source: ${entry.address} (${entry.interfaceName})');
        return entry.internetAddress;
      }
    }

    print(
      'WARNING: no $subnetPrefix'
      'x client IP found — is PC on Camera AP?',
    );
    return null;
  }

  String _subnetPrefix(String host) {
    final dot = host.lastIndexOf('.');
    if (dot <= 0) return '$host.';
    return host.substring(0, dot + 1);
  }

  Future<Map<String, dynamic>> sendCommand(
    Map<String, dynamic> command, {
    Duration timeout = const Duration(seconds: 8),
    int? expectMsgId,
  }) {
    // Chain sends so two HTTP /adjust (or /adjust + /device-status) cannot
    // splice bytes mid-JSON on the camera TCP socket.
    final run = _writeChain.then((_) => _sendCommandBody(
          command,
          timeout: timeout,
          expectMsgId: expectMsgId,
        ));
    _writeChain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Run [action] exclusively on the TCP session (no interleaved commands).
  Future<T> exclusive<T>(Future<T> Function() action) {
    final run = _writeChain.then((_) => action());
    _writeChain = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  /// Write one JSON command — call only inside [exclusive].
  Future<void> writeCommand(Map<String, dynamic> command) async {
    final socket = _socket;
    if (socket == null) {
      throw StateError('TCP socket is not connected');
    }
    final payload = '${jsonEncode(command)}\n';
    final bytes = utf8.encode(payload);
    print('Sending:');
    print(payload.trimRight());
    print(
      'Sending hex (${bytes.length} bytes): '
      '${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}',
    );
    socket.add(bytes);
    await socket.flush();
  }

  /// Wait for next matching response — call only inside [exclusive].
  Future<Map<String, dynamic>> readResponse({
    int? expectMsgId,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final wantId = expectMsgId;
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final decoded = _takeNextMessage();
      if (decoded != null) {
        if (_isNotification(decoded)) {
          _emitNotification(decoded);
          continue;
        }
        final gotId = _asInt(decoded['msg_id'] ?? decoded['msgId']);
        if (wantId != null && gotId != null && gotId != wantId) {
          print(
            'Skipping unmatched response msg_id=$gotId '
            '(waiting for $wantId): $decoded',
          );
          continue;
        }
        print('Received:');
        print(const JsonEncoder.withIndent(' ').convert(decoded));
        return decoded;
      }
      _dataSignal = Completer<void>();
      final remaining = deadline.difference(DateTime.now());
      if (remaining.isNegative) break;
      try {
        await _dataSignal!.future.timeout(remaining);
      } on TimeoutException {
        break;
      }
    }
    throw TimeoutException(
      'Timed out waiting for camera JSON response',
      timeout,
    );
  }

  Future<Map<String, dynamic>> _sendCommandBody(
    Map<String, dynamic> command, {
    required Duration timeout,
    int? expectMsgId,
  }) async {
    await writeCommand(command);
    return readResponse(
      expectMsgId: expectMsgId ?? _asInt(command['msg_id']),
      timeout: timeout,
    );
  }

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }

  /// Drain notification frames while idle (no active command waiter needed).
  void _drainNotificationsOnly() {
    // Only peel notifications from the front; leave responses for sendCommand.
    while (true) {
      final peek = _peekJson();
      if (peek == null) return;
      if (!_isNotification(peek.map)) return;
      _consumePeeked(peek);
      _emitNotification(peek.map);
    }
  }

  Map<String, dynamic>? _takeNextMessage() {
    final peek = _peekJson();
    if (peek == null) return null;
    _consumePeeked(peek);
    return peek.map;
  }

  void _emitNotification(Map<String, dynamic> map) {
    print('Notification:');
    print(const JsonEncoder.withIndent(' ').convert(map));
    final type = '${map['type'] ?? ''}'.trim();
    if (type.isNotEmpty) {
      _lastNotificationType = type;
      _lastNotificationAt = DateTime.now();
      _lastNotificationMap = Map<String, dynamic>.from(map);
    }
    if (type == 'state_change') {
      final param = '${map['param'] ?? ''}'.trim();
      if (param.isNotEmpty) {
        _operatingState = param;
        print('Camera operating state → $_operatingState');
      }
    }
    if (type == 'battery_change') {
      final raw = map['param'];
      final level = raw is int ? raw : int.tryParse('${raw ?? ''}'.trim());
      if (level != null) {
        _lastBatteryLevel = level;
      }
      print('Camera battery_change → ${map['param']}');
    }
    if (!_notifications.isClosed) {
      _notifications.add(map);
    }
  }

  /// Test/diagnostics: inject a fake camera async notification (same path as TCP).
  void injectNotification(Map<String, dynamic> map) {
    _emitNotification(Map<String, dynamic>.from(map));
  }

  /// Wait for an async notification with [type] (e.g. `starting_video_record`).
  ///
  /// Returns the matching notification map.
  Future<Map<String, dynamic>> waitForNotificationType(
    String type, {
    Duration timeout = const Duration(seconds: 10),
    Duration recentWindow = const Duration(seconds: 3),
  }) async {
    final want = type.trim();
    if (want.isEmpty) {
      throw ArgumentError('type must not be empty');
    }
    final lastAt = _lastNotificationAt;
    if (_lastNotificationType == want &&
        lastAt != null &&
        DateTime.now().difference(lastAt) <= recentWindow) {
      print('waitForNotificationType: already saw "$want"');
      return Map<String, dynamic>.from(_lastNotificationMap ?? {'type': want});
    }

    final completer = Completer<Map<String, dynamic>>();
    late final StreamSubscription<Map<String, dynamic>> sub;
    sub = notifications.listen((n) {
      if ('${n['type'] ?? ''}'.trim() == want && !completer.isCompleted) {
        completer.complete(Map<String, dynamic>.from(n));
      }
    });

    try {
      if (_lastNotificationType == want &&
          _lastNotificationAt != null &&
          DateTime.now().difference(_lastNotificationAt!) <= recentWindow) {
        return Map<String, dynamic>.from(
          _lastNotificationMap ?? {'type': want},
        );
      }
      print(
        'waitForNotificationType: waiting for "$want" '
        '(timeout ${timeout.inSeconds}s)',
      );
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'Timed out waiting for notification "$want"',
        timeout,
      );
    } finally {
      await sub.cancel();
    }
  }

  /// Wait for async `state_change` with [expectedParam] (e.g. `idle`).
  ///
  /// If [operatingState] already matches, returns immediately.
  Future<String> waitForStateChange(
    String expectedParam, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final want = expectedParam.trim();
    if (want.isEmpty) {
      throw ArgumentError('expectedParam must not be empty');
    }
    if (_operatingState == want) {
      print('waitForStateChange: already $want');
      return want;
    }

    final completer = Completer<String>();
    late final StreamSubscription<Map<String, dynamic>> sub;
    sub = notifications.listen((n) {
      if ('${n['type'] ?? ''}' != 'state_change') return;
      final param = '${n['param'] ?? ''}'.trim();
      if (param == want && !completer.isCompleted) {
        completer.complete(param);
      }
    });

    try {
      // Re-check after subscribe (race with notification during command).
      if (_operatingState == want) {
        return want;
      }
      print('waitForStateChange: waiting for "$want" (timeout ${timeout.inSeconds}s)');
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'Timed out waiting for state_change "$want" '
        '(last=${_operatingState ?? "unknown"})',
        timeout,
      );
    } finally {
      await sub.cancel();
    }
  }

  /// Camera must notify `state_change: idle` after Menu_Enter / FolderList_Enter
  /// before any Menu_Exit / FolderList_Exit — otherwise the camera can fault.
  Future<void> ensureIdleBeforeExit({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    print(
      'ensureIdleBeforeExit: have ${_operatingState ?? "unknown"} '
      '(need idle before Exit)',
    );
    await waitForStateChange('idle', timeout: timeout);
  }

  /// Notifications: have string `type`, no command `rval`.
  bool _isNotification(Map<String, dynamic> map) {
    final type = map['type'];
    if (type is! String || type.isEmpty) return false;
    if (map.containsKey('rval')) return false;
    return true;
  }

  ({Map<String, dynamic> map, int endExclusive, String fullText})? _peekJson() {
    if (_buffer.isEmpty) return null;
    final text = utf8.decode(_buffer.toBytes(), allowMalformed: true);
    final start = text.indexOf('{');
    if (start < 0) return null;

    var depth = 0;
    var inString = false;
    var escape = false;
    for (var i = start; i < text.length; i++) {
      final ch = text[i];
      if (inString) {
        if (escape) {
          escape = false;
        } else if (ch == '\\') {
          escape = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
        continue;
      }
      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          final slice = text.substring(start, i + 1);
          try {
            final decoded = jsonDecode(slice);
            Map<String, dynamic>? map;
            if (decoded is Map<String, dynamic>) {
              map = decoded;
            } else if (decoded is Map) {
              map = decoded.map(
                (key, value) => MapEntry(key.toString(), value),
              );
            }
            if (map == null) return null;
            return (map: map, endExclusive: i + 1, fullText: text);
          } catch (_) {
            return null;
          }
        }
      }
    }
    return null;
  }

  void _consumePeeked(
    ({Map<String, dynamic> map, int endExclusive, String fullText}) peek,
  ) {
    final remaining = peek.fullText.substring(peek.endExclusive);
    _buffer.clear();
    if (remaining.isNotEmpty) {
      _buffer.add(utf8.encode(remaining));
    }
  }

  Future<int> startSession() async {
    if (_socket == null) {
      throw StateError(
        'TCP link dropped (no_socket_before_start_session) — '
        'cannot send START_SESSION',
      );
    }
    print('TCP START_SESSION: writing msg_id=257 now');
    final response = await sendCommand({
      'token': 0,
      'msg_id': CameraProtocolConfig.startSessionMsgId,
    }, timeout: const Duration(seconds: 10));

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('START_SESSION failed: rval=$rval');
    }

    final param = response['param'];
    final token = param is int ? param : int.tryParse('$param');
    if (token == null) {
      throw StateError('START_SESSION missing token param: $response');
    }

    _sessionToken = token;
    _exitAdjustSendCount = 0;
    print('Session Started');
    print('Token:');
    print('$token');

    // SetClientInfo can fail once after a flaky Wi‑Fi join — retry once.
    try {
      await _sendClientInfo();
    } catch (error) {
      print('SetClientInfo first try failed: $error — retry once');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await _sendClientInfo();
    }
    return token;
  }

  /// Tell camera where to push data (thumb JPEG on :8787) — msg_id 261.
  Future<void> _sendClientInfo() async {
    final token = _sessionToken;
    final ip = _localClientIp;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }
    if (ip == null || ip.isEmpty) {
      throw StateError(
        'No local client IP for msg_id 261 — is PC on Camera AP (192.168.42.x)?',
      );
    }

    print('TCP SetClientInfo type=TCP param=$ip');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.setClientInfoMsgId,
      'type': 'TCP',
      'param': ip,
    }, expectMsgId: CameraProtocolConfig.setClientInfoMsgId);

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('SET_CLIENT_INFO failed: rval=$rval resp=$response');
    }
    print('Client Info Registered: $ip');
  }

  Future<void> stopSession() async {
    final token = _sessionToken;
    if (token == null || _socket == null) return;

    print('Sending STOP_SESSION');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.stopSessionMsgId,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('STOP_SESSION failed: rval=$rval');
    }

    _sessionToken = null;
    print('Session Closed');
  }

  /// Query device status (msg_id 11) using the active session token.
  Future<Map<String, dynamic>> queryDeviceStatus() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'msg_id': CameraProtocolConfig.queryStatusMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('QUERY_STATUS failed: rval=$rval');
    }
    // Keep SSE catch-up cache aligned with camera (not debug injects).
    final rawBattery = response['battery_level'];
    final level = rawBattery is int
        ? rawBattery
        : int.tryParse('${rawBattery ?? ''}'.trim());
    if (level != null) {
      _lastBatteryLevel = level.clamp(0, 5);
    }
    // Authoritative operating mode from camera (msg_id 11 `camera_state`).
    final rawState = response['camera_state'] ?? response['cameraState'];
    if (rawState != null) {
      final state = '$rawState'.trim();
      if (state.isNotEmpty) {
        _operatingState = state;
        print('Camera operating state ← query status: $_operatingState');
      }
    }
    return response;
  }

  /// Start record (msg_id 513). Waits for `starting_video_record`.
  ///
  /// Returns `{ response, event }` where [event] is the camera notification.
  Future<Map<String, dynamic>> startRecord() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'msg_id': CameraProtocolConfig.startRecordMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('START_RECORD failed: rval=$rval');
    }
    final event = await waitForNotificationType(
      'starting_video_record',
      timeout: const Duration(seconds: 10),
    );
    return {
      'response': response,
      'event': event,
    };
  }

  /// Set camera clock (msg_id 2). [param] e.g. `2026-08-06 17:42:33`.
  Future<Map<String, dynamic>> sendSetCameraClock(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP SetCameraClock param=$param');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.setCameraClockMsgId,
      'type': 'camera_clock',
      'param': param,
    }, expectMsgId: CameraProtocolConfig.setCameraClockMsgId);

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('SetCameraClock failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Stop record (msg_id 514). Waits for `video_record_complete` when possible.
  ///
  /// Returns `{ response, event? }` — [event] is the completion notification.
  Future<Map<String, dynamic>> stopRecord() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'msg_id': CameraProtocolConfig.stopRecordMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('STOP_RECORD failed: rval=$rval');
    }
    Map<String, dynamic>? event;
    try {
      event = await waitForNotificationType(
        'video_record_complete',
        timeout: const Duration(seconds: 15),
      );
    } catch (error) {
      print('wait video_record_complete: $error');
    }
    return {
      'response': response,
      'event': event,
    };
  }

  int _exitAdjustSendCount = 0;

  /// Window Adjust (msg_id 2053).
  /// [param] e.g. `Adjust:Enter`, `Adjust:Exit`, `Adjust:Left`,
  /// `Adjust_Continuous:Left`, `Adjust_Continuous:Stop`.
  Future<Map<String, dynamic>> sendWindowAdjust(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    if (param == 'Adjust:Enter' ||
        param == 'Adjust:Exit' ||
        param.startsWith('Exit_Adjust')) {
      _exitAdjustSendCount++;
      print(
        'TCP WindowAdjust count=$_exitAdjustSendCount '
        'param=$param (session token=$token)',
      );
    }

    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.windowAdjustMsgId,
      'param': param,
    }, expectMsgId: CameraProtocolConfig.windowAdjustMsgId);

    final rval = response['rval'];
    final gotId = response['msg_id'] ?? response['msgId'];
    if (gotId != null &&
        gotId != CameraProtocolConfig.windowAdjustMsgId &&
        '$gotId' != '${CameraProtocolConfig.windowAdjustMsgId}') {
      throw StateError(
        'WINDOW_ADJUST unexpected msg_id=$gotId for param=$param resp=$response',
      );
    }
    if (rval != 0 && rval != null) {
      throw StateError('WINDOW_ADJUST failed: rval=$rval param=$param');
    }
    return response;
  }

  /// FolderList enter/exit (msg_id 2055).
  Future<Map<String, dynamic>> sendFolderList(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP FolderList param=$param');
    return sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.folderListMsgId,
      'param': param,
    }, expectMsgId: CameraProtocolConfig.folderListMsgId);
  }

  /// Settings menu enter/exit (msg_id 2055, `Menu_Enter` / `Menu_Exit`).
  /// Waits for the matching ACK (`rval` / `msg_id` 2055).
  Future<Map<String, dynamic>> sendSettingsMenu(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP SettingsMenu param=$param');
    final response = await sendCommand(
      {
        'token': token,
        'msg_id': CameraProtocolConfig.settingsMenuMsgId,
        'param': param,
      },
      expectMsgId: CameraProtocolConfig.settingsMenuMsgId,
    );

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError(
        'Settings menu failed: rval=$rval param=$param resp=$response',
      );
    }
    return response;
  }

  /// Current settings list (msg_id 2049).
  Future<Map<String, dynamic>> getCameraSettings() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP GetSettings msg_id=${CameraProtocolConfig.getSettingsMsgId}');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.getSettingsMsgId,
    }, expectMsgId: CameraProtocolConfig.getSettingsMsgId);

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('GetSettings failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Options for one setting key (msg_id 2050). Icons ignored for now.
  Future<Map<String, dynamic>> getSettingOptions(String key) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP GetSettingOptions key=$key');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.getSettingOptionsMsgId,
      'param': key,
    }, expectMsgId: CameraProtocolConfig.getSettingOptionsMsgId);

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('GetSettingOptions failed: rval=$rval key=$key resp=$response');
    }
    return response;
  }

  /// Apply setting (msg_id 2052, param `Key:Value`).
  Future<Map<String, dynamic>> setCameraSetting(String key, String value) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final param = '$key:$value';
    print('TCP SetSetting param=$param');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.setSettingMsgId,
      'param': param,
    }, expectMsgId: CameraProtocolConfig.setSettingMsgId);

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('SetSetting failed: rval=$rval param=$param resp=$response');
    }
    return response;
  }

  /// Directory / file listing (msg_id 1282).
  Future<Map<String, dynamic>> sendLs(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP LS param=$param');
    return sendCommand({
      'msg_id': CameraProtocolConfig.lsMsgId,
      'token': token,
      'param': param,
    }, expectMsgId: CameraProtocolConfig.lsMsgId, timeout: const Duration(seconds: 30));
  }

  /// Media file info (msg_id 1026).
  Future<Map<String, dynamic>> sendFileInfo(String remotePath) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP FileInfo path=$remotePath');
    return sendCommand({
      'msg_id': CameraProtocolConfig.fileInfoMsgId,
      'token': token,
      'param': remotePath,
    }, expectMsgId: CameraProtocolConfig.fileInfoMsgId, timeout: const Duration(seconds: 15));
  }

  /// Delete a media file on camera (msg_id 1281).
  Future<Map<String, dynamic>> sendDeleteFile(String remotePath) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP DeleteFile(1281) path=$remotePath');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.deleteFileMsgId,
      'param': remotePath,
    }, expectMsgId: CameraProtocolConfig.deleteFileMsgId, timeout: const Duration(seconds: 20));

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('DeleteFile failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Delete an entire folder on camera (msg_id 2056).
  ///
  /// [folderPath] like `/tmp/SD0/VIDEOS/01-01-2026` — no trailing slash.
  ///
  /// Do not use after deleting the last file with [sendDeleteFile] — the camera
  /// removes the empty folder automatically. Use this to wipe a whole folder.
  Future<Map<String, dynamic>> sendDeleteFolder(String folderPath) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    var path = folderPath.trim();
    while (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }

    print('TCP DeleteFolder(2056) path=$path');
    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.deleteFolderMsgId,
      'param': path,
    }, expectMsgId: CameraProtocolConfig.deleteFolderMsgId, timeout: const Duration(seconds: 20));

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('DeleteFolder failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Request JPEG thumb (msg_id 1025).
  ///
  /// Camera-X1 hosts the data socket on :8787 — App must connect **outbound**
  /// immediately after writing 1025, then read [size] JPEG bytes.
  Future<Uint8List?> sendGetThumb(String remotePath) {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    return exclusive(() async {
      final epoch = _linkEpoch;
      print('TCP GetThumb path=$remotePath');
      await writeCommand({
        'param': remotePath,
        'msg_id': CameraProtocolConfig.getFileMsgId,
        'token': token,
        'type': 'thumb',
      });
      if (_linkEpoch != epoch || _socket == null) {
        throw StateError('TCP link dropped before thumb data connect');
      }

      final data = await Socket.connect(
        CameraProtocolConfig.commandIp,
        CameraProtocolConfig.thumbnailPort,
        timeout: const Duration(seconds: 3),
      );
      _trackOwned(data);
      _dataSockets.add(data);
      print(
        'TCP socket OPEN thumb '
        'local=${data.address.address}:${data.port} '
        '-> ${data.remoteAddress.address}:${CameraProtocolConfig.thumbnailPort} '
        'epoch=$epoch',
      );
      if (_linkEpoch != epoch || _socket == null) {
        print('GetThumb: discarding :8787 socket after link teardown');
        await _closeOwnedSocket(data, graceful: false);
        throw StateError('TCP link dropped during thumb data connect');
      }
      StreamSubscription<List<int>>? sub;
      try {
        print(
          'Thumb data connected '
          '${data.address.address}:${data.port} -> '
          '${data.remoteAddress.address}:${CameraProtocolConfig.thumbnailPort}',
        );

        final builder = BytesBuilder(copy: false);
        sub = data.listen(
          builder.add,
          onError: (_) {},
          cancelOnError: true,
        );

        final resp = await readResponse(
          expectMsgId: CameraProtocolConfig.getFileMsgId,
          timeout: const Duration(seconds: 8),
        );
        final rval = resp['rval'] ?? resp['Rval'];
        if (rval != null && rval != 0 && '$rval' != '0') {
          print('GetThumb rval!=0: $resp');
          return null;
        }
        final size = _asInt(resp['size']) ?? 0;
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(deadline)) {
          if (_linkEpoch != epoch) {
            throw StateError('TCP link dropped during thumb transfer');
          }
          if (size > 0 && builder.length >= size) break;
          if (size <= 0 && builder.length >= 4) {
            final peek = builder.toBytes();
            for (var i = 0; i < peek.length - 1; i++) {
              if (peek[i] == 0xff && peek[i + 1] == 0xd9) {
                final jpeg = Uint8List.fromList(peek.sublist(0, i + 2));
                print('Thumb JPEG bytes=${jpeg.length}');
                return jpeg;
              }
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        var jpeg = builder.takeBytes();
        if (size > 0 && jpeg.length >= size) {
          jpeg = Uint8List.fromList(jpeg.sublist(0, size));
        }
        if (jpeg.length < 2 || jpeg[0] != 0xff || jpeg[1] != 0xd8) {
          print('Thumb payload not JPEG (len=${jpeg.length})');
          return null;
        }
        print('Thumb JPEG bytes=${jpeg.length}');
        return jpeg;
      } finally {
        await sub?.cancel();
        await _closeOwnedSocket(data, graceful: true);
      }
    });
  }

  /// Request full media file (msg_id 1285) and stream bytes from camera :8787
  /// into [sink]. Reports [onProgress] as data arrives.
  ///
  /// Camera reply includes `size` / `rem_size`; after transfer it may notify
  /// `get_file_complete` (msg_id 7) on the command socket.
  ///
  /// Exclusive lock is only held for 1285 write + ACK + opening :8787.
  /// The byte stream itself must **not** block Heart_Beat on :7878.
  ///
  /// [byteOffset] resumes from that byte (Ambarella `offset` field). Progress
  /// [onProgress] reports absolute file position (`byteOffset + segment`).
  Future<({int size, int received, Map<String, dynamic>? completeNotif})>
      sendGetFile(
    String remotePath, {
    required IOSink sink,
    void Function(int received, int total)? onProgress,
    int byteOffset = 0,
  }) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }
    final startOffset = byteOffset < 0 ? 0 : byteOffset;
    final epoch = _linkEpoch;

    Socket? data;
    StreamSubscription<List<int>>? sub;
    StreamSubscription<Map<String, dynamic>>? notifSub;
    var segmentReceived = 0;
    var fileTotal = 0;
    var socketDone = false;
    Object? socketError;
    var lastProgressAt = DateTime.now();
    Map<String, dynamic>? completeNotif;

    try {
      await exclusive(() async {
        print('TCP GetFile(1285) path=$remotePath offset=$startOffset');
        await writeCommand({
          'token': token,
          'fetch_size': 0,
          'offset': startOffset,
          'param': remotePath,
          'msg_id': CameraProtocolConfig.downloadFileMsgId,
        });
        if (_linkEpoch != epoch || _socket == null) {
          throw StateError('TCP link dropped before file data connect');
        }

        data = await Socket.connect(
          CameraProtocolConfig.commandIp,
          CameraProtocolConfig.thumbnailPort,
          timeout: const Duration(seconds: 5),
        );
        _trackOwned(data!);
        _dataSockets.add(data!);
        print(
          'TCP socket OPEN file '
          'local=${data!.address.address}:${data!.port} '
          '-> ${data!.remoteAddress.address}:${CameraProtocolConfig.thumbnailPort} '
          'epoch=$epoch',
        );
        if (_linkEpoch != epoch || _socket == null) {
          print('GetFile: discarding :8787 socket after link teardown');
          await _closeOwnedSocket(data!, graceful: false);
          data = null;
          throw StateError('TCP link dropped during file data connect');
        }

        print(
          'File data connected '
          '${data!.address.address}:${data!.port} -> '
          '${data!.remoteAddress.address}:${CameraProtocolConfig.thumbnailPort}',
        );

        sub = data!.listen(
          (chunk) {
            sink.add(chunk);
            segmentReceived += chunk.length;
            lastProgressAt = DateTime.now();
            if (fileTotal > 0) {
              onProgress?.call(startOffset + segmentReceived, fileTotal);
            }
          },
          onError: (Object e) {
            print('File data socket error: $e');
            socketError = e;
          },
          onDone: () {
            socketDone = true;
          },
          cancelOnError: false,
        );

        notifSub = notifications.listen((n) {
          final type = '${n['type'] ?? ''}';
          if (type == 'get_file_complete') {
            completeNotif = n;
          }
        });

        final resp = await readResponse(
          expectMsgId: CameraProtocolConfig.downloadFileMsgId,
          timeout: const Duration(seconds: 15),
        );
        final rval = resp['rval'] ?? resp['Rval'];
        if (rval != null && rval != 0 && '$rval' != '0') {
          throw StateError('GetFile rval!=0: $resp');
        }
        final sizeField = _asInt(resp['size']);
        final remField = _asInt(resp['rem_size']);
        if (sizeField != null && sizeField > 0) {
          fileTotal = startOffset > 0 && remField != null && remField > 0
              ? startOffset + remField
              : sizeField;
          if (startOffset > 0 &&
              remField != null &&
              sizeField == remField) {
            fileTotal = startOffset + remField;
          }
        } else if (remField != null && remField > 0) {
          fileTotal = startOffset + remField;
        }
        print(
          'GetFile size=$sizeField rem_size=$remField '
          'fileTotal=$fileTotal offset=$startOffset — '
          'releasing command socket for Heart_Beat',
        );
        onProgress?.call(startOffset + segmentReceived, fileTotal);
      });

      if (_linkEpoch != epoch) {
        throw StateError('TCP link dropped during file transfer');
      }

      final expectSegment = fileTotal > startOffset
          ? fileTotal - startOffset
          : 0;
      final waitSec = expectSegment <= 0
          ? 120
          : (expectSegment / 50000).ceil().clamp(60, 3600);
      final deadline = DateTime.now().add(Duration(seconds: waitSec));
      const stallLimit = Duration(seconds: 25);
      while (DateTime.now().isBefore(deadline)) {
        if (_linkEpoch != epoch) {
          throw StateError('TCP link dropped during file transfer');
        }
        if (expectSegment > 0 && segmentReceived >= expectSegment) break;
        if (fileTotal > 0 && startOffset + segmentReceived >= fileTotal) {
          break;
        }
        if (completeNotif != null &&
            fileTotal > 0 &&
            startOffset + segmentReceived >= fileTotal * 0.99) {
          break;
        }
        if (socketDone || socketError != null) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          break;
        }
        if (segmentReceived > 0 &&
            DateTime.now().difference(lastProgressAt) > stallLimit) {
          print(
            'GetFile stall: no data for ${stallLimit.inSeconds}s '
            'at ${startOffset + segmentReceived}/$fileTotal',
          );
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (fileTotal > 0) {
          onProgress?.call(startOffset + segmentReceived, fileTotal);
        }
      }

      await sink.flush();

      final absoluteReceived = startOffset + segmentReceived;
      if (fileTotal > 0 && absoluteReceived < fileTotal) {
        throw StateError(
          'GetFile incomplete: received=$absoluteReceived expected=$fileTotal',
        );
      }

      if (completeNotif == null) {
        final nDeadline = DateTime.now().add(const Duration(seconds: 3));
        while (completeNotif == null && DateTime.now().isBefore(nDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      if (completeNotif != null) {
        print('GetFile complete notif: $completeNotif');
      } else {
        print('GetFile: no get_file_complete notif (ok if bytes complete)');
      }

      print('GetFile done received=$absoluteReceived/$fileTotal');
      return (
        size: fileTotal > 0 ? fileTotal : absoluteReceived,
        received: absoluteReceived,
        completeNotif: completeNotif,
      );
    } finally {
      await notifSub?.cancel();
      await sub?.cancel();
      if (data != null) {
        await _closeOwnedSocket(data, graceful: true);
      }
    }
  }

  Future<void> disconnect({bool sendStopSession = true}) {
    return _runLifecycle(() => _disconnectBody(sendStopSession: sendStopSession));
  }

  Future<void> _disconnectBody({required bool sendStopSession}) async {
    try {
      if (sendStopSession && _sessionToken != null && _socket != null) {
        await stopSession().timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      // Best-effort STOP_SESSION when tearing down.
    } finally {
      // Clear token before close so socket onDone does not fire [onLinkLost].
      _linkEpoch++;
      _sessionToken = null;
      final socket = _socket;
      _socket = null;
      _localClientIp = null;
      _buffer.clear();
      _writeChain = Future<void>.value();
      final signal = _dataSignal;
      if (signal != null && !signal.isCompleted) {
        signal.completeError(StateError('TCP disconnected'));
      }
      await _socketSub?.cancel();
      _socketSub = null;
      // Ensure command socket is in the owned set, then close everything
      // (command + any :8787 still held by a racing GetThumb/GetFile).
      if (socket != null) {
        _ownedSockets.add(socket);
      }
      await _closeAllOwnedSockets(graceful: true);
    }
  }

  /// Abort a hung write/read (e.g. camera powered off mid Heart_Beat).
  void forceDropLink([String reason = 'force_drop']) {
    print('TCP forceDropLink ($reason)');
    _linkEpoch++;
    _sessionToken = null;
    final socket = _socket;
    _socket = null;
    _localClientIp = null;
    _buffer.clear();
    // Break a hung command chain so later ops (and reconnect) do not wait forever.
    _writeChain = Future<void>.value();
    final signal = _dataSignal;
    if (signal != null && !signal.isCompleted) {
      signal.completeError(StateError('TCP force dropped ($reason)'));
    }
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    if (socket != null) {
      _ownedSockets.add(socket);
    }
    _destroyAllOwnedSocketsSync();
  }
  ///
  /// Camera replies `{rval:0, msg_id:2053, param:"Heart_Beat"}`.
  /// If the camera does not see the next beat within [intervalMs], it drops
  /// the link; if we get no ACK, the Bridge treats the session as lost.
  Future<void> sendHeartBeat({
    int intervalMs = CameraProtocolConfig.heartBeatTimeoutMs,
  }) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'token': token,
      'msg_id': CameraProtocolConfig.heartBeatMsgId,
      'param': 'Heart_Beat:$intervalMs',
    }, expectMsgId: CameraProtocolConfig.heartBeatMsgId,
        timeout: const Duration(seconds: 3));

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('Heart_Beat failed: rval=$rval resp=$response');
    }
    final param = '${response['param'] ?? ''}'.trim();
    if (param.isNotEmpty &&
        param.toLowerCase() != 'heart_beat' &&
        !param.toLowerCase().startsWith('heart_beat')) {
      print('Heart_Beat unexpected param=$param (continuing)');
    }
  }

  Future<List<({String interfaceName, String address, InternetAddress internetAddress})>>
      _listLocalIpv4() async {
    final result =
        <({String interfaceName, String address, InternetAddress internetAddress})>[];
    try {
      // Windows: do not filter by type — can return an empty list.
      final interfaces = await NetworkInterface.list(
        includeLinkLocal: true,
        includeLoopback: true,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4) {
            result.add((
              interfaceName: iface.name,
              address: addr.address,
              internetAddress: addr,
            ));
          }
        }
      }
    } catch (error) {
      print('NetworkInterface.list failed: $error');
    }
    return result;
  }
}

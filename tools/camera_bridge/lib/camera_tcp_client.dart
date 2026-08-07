import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'bridge_config.dart';

/// TCP JSON client for Camera-X1 command port (no length header).
///
/// Multiplexes command responses and async notifications on one socket.
class CameraTcpClient {
  Socket? _socket;
  int? _sessionToken;
  /// Local Wi‑Fi client IP on the camera subnet (e.g. 192.168.42.6).
  String? _localClientIp;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  Completer<void>? _dataSignal;

  /// Serialize all TCP writes — concurrent Bridge HTTP handlers otherwise
  /// interleave JSON bytes on the socket (camera parse crash).
  Future<void> _writeChain = Future<void>.value();

  final StreamController<Map<String, dynamic>> _notifications =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Unsolicited camera JSON (notifications) — not command replies.
  Stream<Map<String, dynamic>> get notifications => _notifications.stream;

  bool get isConnected => _socket != null;
  int? get sessionToken => _sessionToken;
  String? get localClientIp => _localClientIp;

  Future<void> connect(String host, int port) async {
    await disconnect(sendStopSession: false);

    print('TCP Connecting:');
    print('$host:$port');

    final source = await _resolveSourceAddress(host);
    // Keep the intentional bind IP — Windows often mis-reports socket.address
    // as the camera/gateway (192.168.42.1), which would break msg_id 261.
    _localClientIp = source?.address;

    _socket = await Socket.connect(
      host,
      port,
      sourceAddress: source,
      timeout: const Duration(seconds: 8),
    );

    final bound = _socket!.address.address;
    print(
      'TCP Connected: reported-local $bound:${_socket!.port} '
      '-> peer $host:$port (clientInfoIp=$_localClientIp)',
    );
    if (_localClientIp == null ||
        _localClientIp!.isEmpty ||
        _localClientIp == host ||
        _localClientIp == BridgeConfig.commandIp) {
      if (bound.isNotEmpty &&
          bound != '0.0.0.0' &&
          bound != host &&
          bound != BridgeConfig.commandIp) {
        _localClientIp = bound;
      }
    } else if (bound == host || bound == BridgeConfig.commandIp) {
      print(
        'WARNING: socket.address is $bound (camera) — '
        'keeping client IP $_localClientIp for msg_id 261',
      );
    }

    _socket!.listen(
      (List<int> data) {
        _buffer.add(data);
        _drainNotificationsOnly();
        final signal = _dataSignal;
        if (signal != null && !signal.isCompleted) {
          signal.complete();
        }
      },
      onError: (Object error, StackTrace stack) {
        print('TCP error: $error');
      },
      onDone: () {
        print('TCP closed by peer');
        _socket = null;
        _sessionToken = null;
        _localClientIp = null;
      },
      cancelOnError: true,
    );
  }

  /// Bind to this PC's client IP on the camera subnet (e.g. 192.168.42.6),
  /// never to the camera/gateway IP itself.
  Future<InternetAddress?> _resolveSourceAddress(String host) async {
    final subnetPrefix = _subnetPrefix(host);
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
    if (!_notifications.isClosed) {
      _notifications.add(map);
    }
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
    final response = await sendCommand({
      'token': 0,
      'msg_id': BridgeConfig.startSessionMsgId,
    });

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

    await _sendClientInfo();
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
      'msg_id': BridgeConfig.setClientInfoMsgId,
      'type': 'TCP',
      'param': ip,
    }, expectMsgId: BridgeConfig.setClientInfoMsgId);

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
      'msg_id': BridgeConfig.stopSessionMsgId,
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
      'msg_id': BridgeConfig.queryStatusMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('QUERY_STATUS failed: rval=$rval');
    }
    return response;
  }

  /// Start record (msg_id 513). Response accepts the command only.
  Future<Map<String, dynamic>> startRecord() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'msg_id': BridgeConfig.startRecordMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('START_RECORD failed: rval=$rval');
    }
    return response;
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
      'msg_id': BridgeConfig.setCameraClockMsgId,
      'type': 'camera_clock',
      'param': param,
    }, expectMsgId: BridgeConfig.setCameraClockMsgId);

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('SetCameraClock failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Stop record (msg_id 514). Response may include file path param.
  Future<Map<String, dynamic>> stopRecord() async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    final response = await sendCommand({
      'msg_id': BridgeConfig.stopRecordMsgId,
      'token': token,
    });

    final rval = response['rval'];
    if (rval != 0 && rval != null) {
      throw StateError('STOP_RECORD failed: rval=$rval');
    }
    return response;
  }

  int _exitAdjustSendCount = 0;

  /// Window Adjust (msg_id 2053). [param] e.g. `Adjust:Left`, `Exit_Adjust:`.
  Future<Map<String, dynamic>> sendWindowAdjust(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    if (param.startsWith('Exit_Adjust')) {
      _exitAdjustSendCount++;
      print(
        'TCP Exit_Adjust count=$_exitAdjustSendCount '
        'param=$param (session token=$token)',
      );
    }

    final response = await sendCommand({
      'token': token,
      'msg_id': BridgeConfig.windowAdjustMsgId,
      'param': param,
    }, expectMsgId: BridgeConfig.windowAdjustMsgId);

    final rval = response['rval'];
    final gotId = response['msg_id'] ?? response['msgId'];
    if (gotId != null &&
        gotId != BridgeConfig.windowAdjustMsgId &&
        '$gotId' != '${BridgeConfig.windowAdjustMsgId}') {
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
      'msg_id': BridgeConfig.folderListMsgId,
      'param': param,
    }, expectMsgId: BridgeConfig.folderListMsgId);
  }

  /// Directory / file listing (msg_id 1282).
  Future<Map<String, dynamic>> sendLs(String param) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP LS param=$param');
    return sendCommand({
      'msg_id': BridgeConfig.lsMsgId,
      'token': token,
      'param': param,
    }, expectMsgId: BridgeConfig.lsMsgId, timeout: const Duration(seconds: 30));
  }

  /// Media file info (msg_id 1026).
  Future<Map<String, dynamic>> sendFileInfo(String remotePath) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP FileInfo path=$remotePath');
    return sendCommand({
      'msg_id': BridgeConfig.fileInfoMsgId,
      'token': token,
      'param': remotePath,
    }, expectMsgId: BridgeConfig.fileInfoMsgId, timeout: const Duration(seconds: 15));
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
      'msg_id': BridgeConfig.deleteFileMsgId,
      'param': remotePath,
    }, expectMsgId: BridgeConfig.deleteFileMsgId, timeout: const Duration(seconds: 20));

    final rval = response['rval'] ?? response['Rval'];
    if (rval != null && rval != 0 && '$rval' != '0') {
      throw StateError('DeleteFile failed: rval=$rval resp=$response');
    }
    return response;
  }

  /// Delete an entire folder on camera (msg_id 2056).
  ///
  /// Do not use after deleting the last file with [sendDeleteFile] — the camera
  /// removes the empty folder automatically. Use this to wipe a whole folder.
  Future<Map<String, dynamic>> sendDeleteFolder(String folderPath) async {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    print('TCP DeleteFolder(2056) path=$folderPath');
    final response = await sendCommand({
      'token': token,
      'msg_id': BridgeConfig.deleteFolderMsgId,
      'param': folderPath,
    }, expectMsgId: BridgeConfig.deleteFolderMsgId, timeout: const Duration(seconds: 20));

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
      print('TCP GetThumb path=$remotePath');
      await writeCommand({
        'param': remotePath,
        'msg_id': BridgeConfig.getFileMsgId,
        'token': token,
        'type': 'thumb',
      });

      final data = await Socket.connect(
        BridgeConfig.commandIp,
        BridgeConfig.thumbnailPort,
        timeout: const Duration(seconds: 3),
      );
      print(
        'Thumb data connected '
        '${data.address.address}:${data.port} -> '
        '${data.remoteAddress.address}:${BridgeConfig.thumbnailPort}',
      );

      final builder = BytesBuilder(copy: false);
      final sub = data.listen(
        builder.add,
        onError: (_) {},
        cancelOnError: true,
      );

      try {
        final resp = await readResponse(
          expectMsgId: BridgeConfig.getFileMsgId,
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
        await sub.cancel();
        data.destroy();
      }
    });
  }

  /// Request full media file (msg_id 1285) and stream bytes from camera :8787
  /// into [sink]. Reports [onProgress] as data arrives.
  ///
  /// Camera reply includes `size` / `rem_size`; after transfer it may notify
  /// `get_file_complete` (msg_id 7) on the command socket.
  Future<({int size, int received, Map<String, dynamic>? completeNotif})>
      sendGetFile(
    String remotePath, {
    required IOSink sink,
    void Function(int received, int total)? onProgress,
  }) {
    final token = _sessionToken;
    if (token == null || _socket == null) {
      throw StateError('No active session — connect first');
    }

    return exclusive(() async {
      print('TCP GetFile(1285) path=$remotePath');
      await writeCommand({
        'token': token,
        'fetch_size': 0,
        'offset': 0,
        'param': remotePath,
        'msg_id': BridgeConfig.downloadFileMsgId,
      });

      final data = await Socket.connect(
        BridgeConfig.commandIp,
        BridgeConfig.thumbnailPort,
        timeout: const Duration(seconds: 5),
      );
      print(
        'File data connected '
        '${data.address.address}:${data.port} -> '
        '${data.remoteAddress.address}:${BridgeConfig.thumbnailPort}',
      );

      var received = 0;
      var total = 0;
      final sub = data.listen(
        (chunk) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            onProgress?.call(received, total);
          }
        },
        onError: (Object e) {
          print('File data socket error: $e');
        },
        cancelOnError: true,
      );

      Map<String, dynamic>? completeNotif;
      late final StreamSubscription<Map<String, dynamic>> notifSub;
      notifSub = notifications.listen((n) {
        final type = '${n['type'] ?? ''}';
        if (type == 'get_file_complete') {
          completeNotif = n;
        }
      });

      try {
        final resp = await readResponse(
          expectMsgId: BridgeConfig.downloadFileMsgId,
          timeout: const Duration(seconds: 15),
        );
        final rval = resp['rval'] ?? resp['Rval'];
        if (rval != null && rval != 0 && '$rval' != '0') {
          throw StateError('GetFile rval!=0: $resp');
        }
        total = _asInt(resp['size']) ?? _asInt(resp['rem_size']) ?? 0;
        print('GetFile size=$total rem_size=${resp['rem_size']}');
        onProgress?.call(received, total);

        // Large files on Wi‑Fi AP: allow generous time (~50 KB/s floor).
        final waitSec = total <= 0
            ? 120
            : (total / 50000).ceil().clamp(60, 3600);
        final deadline = DateTime.now().add(Duration(seconds: waitSec));
        while (DateTime.now().isBefore(deadline)) {
          if (total > 0 && received >= total) break;
          if (completeNotif != null && total > 0 && received >= total * 0.99) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (total > 0) {
            onProgress?.call(received, total);
          }
        }

        await sink.flush();

        if (total > 0 && received < total) {
          throw StateError(
            'GetFile incomplete: received=$received expected=$total',
          );
        }

        // Brief wait for get_file_complete if it has not arrived yet.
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

        print('GetFile done received=$received/$total');
        return (
          size: total,
          received: received,
          completeNotif: completeNotif,
        );
      } finally {
        await notifSub.cancel();
        await sub.cancel();
        data.destroy();
      }
    });
  }

  Future<void> disconnect({bool sendStopSession = true}) async {
    try {
      if (sendStopSession && _sessionToken != null && _socket != null) {
        await stopSession();
      }
    } finally {
      await _socket?.close();
      _socket = null;
      _sessionToken = null;
      _localClientIp = null;
      _buffer.clear();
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

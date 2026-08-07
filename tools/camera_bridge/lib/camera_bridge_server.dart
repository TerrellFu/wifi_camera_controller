import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import 'bridge_config.dart';
import 'camera_tcp_client.dart';
import 'playback_catalog_service.dart';
import 'playback_download_service.dart';

class CameraBridgeServer {
  CameraBridgeServer({CameraTcpClient? tcpClient})
      : _tcp = tcpClient ?? CameraTcpClient() {
    _playback = PlaybackCatalogService(_tcp);
    _downloads = PlaybackDownloadService(_tcp);
  }

  final CameraTcpClient _tcp;
  late final PlaybackCatalogService _playback;
  late final PlaybackDownloadService _downloads;
  HttpServer? _server;
  DateTime? _lastDeviceStatusAt;

  /// Minimum gap between camera msg_id 11 queries (blocks runaway clients).
  static const _deviceStatusMinInterval = Duration(milliseconds: 800);

  Future<void> start({
    Object? address,
    int port = BridgeConfig.httpPort,
  }) async {
    // Bind IPv4 so http://127.0.0.1 and http://localhost both work on Windows.
    final bindAddress = address ?? InternetAddress.anyIPv4;

    final router = Router()
      ..post('/connect', _handleConnect)
      ..post('/disconnect', _handleDisconnect)
      ..get('/session', _handleSession)
      // Legacy alias — session only. Must NOT query camera (old tabs/tools polled this).
      ..get('/status', _handleSession)
      ..get('/device-status', _handleDeviceStatus)
      ..post('/record/start', _handleRecordStart)
      ..post('/record/stop', _handleRecordStop)
      ..post('/camera/clock', _handleSetCameraClock)
      ..post('/adjust', _handleAdjust)
      ..post('/playback/enter', _handlePlaybackEnter)
      ..post('/playback/exit', _handlePlaybackExit)
      ..get('/playback/index', _handlePlaybackIndex)
      ..get('/playback/videos', _handlePlaybackVideos)
      ..get('/playback/thumb', _handlePlaybackThumb)
      ..get('/playback/bench', _handlePlaybackBench)
      ..post('/playback/download', _handlePlaybackDownloadStart)
      ..get('/playback/download', _handlePlaybackDownloadStatus)
      ..get('/playback/media', _handlePlaybackMedia)
      ..post('/playback/delete', _handlePlaybackDelete)
      ..post('/playback/delete_folder', _handlePlaybackDeleteFolder)
      ..get('/events', _handleEvents)
      ..options('/<path|.*>', _handleOptions);

    final handler = const Pipeline()
        .addMiddleware(_corsMiddleware())
        .addMiddleware(logRequests())
        .addHandler(router.call);

    _server = await shelf_io.serve(handler, bindAddress, port);
    print('Camera Bridge Started');
    print('Listening on http://127.0.0.1:$port');
  }

  Future<void> stop() async {
    try {
      await _playback.exit();
    } catch (_) {}
    _playback.clearCache();
    await _downloads.clearAll();
    await _tcp.disconnect();
    await _server?.close(force: true);
    _server = null;
  }

  Future<Response> _handlePlaybackEnter(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      await _playback.enter();
      return _json({'success': true});
    } catch (error) {
      print('Playback enter failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handlePlaybackExit(Request request) async {
    try {
      await _playback.exit();
      return _json({'success': true});
    } catch (error) {
      print('Playback exit failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Light LS-only index (no enter / info / thumbs).
  ///
  /// Example: `GET /playback/index?vw=390&vh=700` or `?offset=0&limit=50`.
  Future<Response> _handlePlaybackIndex(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final offset =
          int.tryParse(request.url.queryParameters['offset'] ?? '');
      final limit = int.tryParse(request.url.queryParameters['limit'] ?? '');
      final vw = double.tryParse(request.url.queryParameters['vw'] ?? '');
      final vh = double.tryParse(request.url.queryParameters['vh'] ?? '');
      print(
        'GET /playback/index offset=$offset limit=$limit vw=$vw vh=$vh',
      );
      final folders = await _playback.fetchIndex(
        offset: offset,
        limit: (limit != null && limit > 0) ? limit : null,
        viewportWidth: vw,
        viewportHeight: vh,
      );
      return _json({
        'success': true,
        'folders': folders,
        'partial':
            (limit != null && limit > 0) || (vw != null && vh != null),
      });
    } catch (error) {
      print('Playback index failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handlePlaybackThumb(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final path = request.url.queryParameters['path'] ?? '';
      if (path.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing path query',
        }, statusCode: 400);
      }
      final metaParam =
          request.url.queryParameters['meta']?.toLowerCase() ?? '';
      final withMeta = metaParam == '1' || metaParam == 'true';
      print('GET /playback/thumb path=$path meta=$withMeta');
      if (withMeta) {
        final payload = await _playback.fetchThumbWithMeta(path);
        if (payload == null) {
          return _json({
            'success': false,
            'error': 'No thumbnail/meta (unreadable or failed)',
          }, statusCode: 502);
        }
        return _json(payload);
      }
      final jpeg = await _playback.fetchThumb(path);
      if (jpeg == null || jpeg.isEmpty) {
        return _json({
          'success': false,
          'error': 'No thumbnail data',
        }, statusCode: 502);
      }
      return _json({
        'success': true,
        'path': path,
        'size': jpeg.length,
        'thumbnail_base64': base64Encode(jpeg),
      });
    } catch (error) {
      print('Playback thumb failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Timing probe: file info + thumb (+ base64) for newest readable videos.
  ///
  /// Example: `GET /playback/bench?count=12` (after POST /connect + /playback/enter).
  Future<Response> _handlePlaybackBench(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final count =
          int.tryParse(request.url.queryParameters['count'] ?? '') ?? 10;
      print('GET /playback/bench count=$count');
      final sw = Stopwatch()..start();
      final result = await _playback.runTimingBench(count: count.clamp(1, 40));
      sw.stop();
      result['wall_ms'] = sw.elapsedMilliseconds;
      return _json(result);
    } catch (error) {
      print('Playback bench failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handlePlaybackVideos(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final thumbsParam = request.url.queryParameters['thumbs']?.toLowerCase();
      final fetchThumbs = thumbsParam == '1' || thumbsParam == 'true';
      final limitRaw = request.url.queryParameters['limit'];
      final limit = limitRaw == null ? null : int.tryParse(limitRaw);
      final vw = double.tryParse(request.url.queryParameters['vw'] ?? '');
      final vh = double.tryParse(request.url.queryParameters['vh'] ?? '');
      print(
        'GET /playback/videos thumbs=$fetchThumbs limit=$limit vw=$vw vh=$vh',
      );
      final folders = await _playback.fetchCatalog(
        fetchThumbnails: fetchThumbs,
        limit: (limit != null && limit > 0) ? limit : null,
        viewportWidth: vw,
        viewportHeight: vh,
      );
      return _json({
        'success': true,
        'folders': folders,
        'partial': (limit != null && limit > 0) || (vw != null && vh != null),
      });
    } catch (error) {
      print('Playback videos failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Start MP4 download (msg_id 1285 + :8787). Body: `{ "path": "..." }`.
  Future<Response> _handlePlaybackDownloadStart(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final body = jsonDecode(await request.readAsString());
      if (body is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object',
        }, statusCode: 400);
      }
      final path = '${body['path'] ?? ''}'.trim();
      if (path.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing path',
        }, statusCode: 400);
      }
      print('POST /playback/download path=$path');
      final job = await _downloads.start(path);
      return _json({
        'success': true,
        ...job.toJson(),
      });
    } catch (error) {
      print('Playback download start failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Poll download progress: `GET /playback/download?job_id=...`
  Future<Response> _handlePlaybackDownloadStatus(Request request) async {
    final id = request.url.queryParameters['job_id'] ?? '';
    if (id.isEmpty) {
      return _json({
        'success': false,
        'error': 'Missing job_id',
      }, statusCode: 400);
    }
    final job = _downloads.job(id);
    if (job == null) {
      return _json({
        'success': false,
        'error': 'Unknown job_id',
      }, statusCode: 404);
    }
    return _json({
      'success': true,
      ...job.toJson(),
    });
  }

  /// Delete a video on camera (msg_id 1281). Body: `{ "path": "..." }`.
  /// Last file in a folder: camera removes the empty folder; no 2056 follow-up.
  Future<Response> _handlePlaybackDelete(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final body = jsonDecode(await request.readAsString());
      if (body is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object',
        }, statusCode: 400);
      }
      final path = '${body['path'] ?? ''}'.trim();
      if (path.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing path',
        }, statusCode: 400);
      }
      print('POST /playback/delete path=$path');
      await _playback.deleteVideo(path);
      await _downloads.purgeLocal(path);
      return _json({
        'success': true,
        'path': path,
      });
    } catch (error) {
      print('Playback delete failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Delete an entire folder on camera (msg_id 2056). Body: `{ "path": "..." }`.
  Future<Response> _handlePlaybackDeleteFolder(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final body = jsonDecode(await request.readAsString());
      if (body is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object',
        }, statusCode: 400);
      }
      final path = '${body['path'] ?? ''}'.trim();
      if (path.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing path',
        }, statusCode: 400);
      }
      print('POST /playback/delete_folder path=$path');
      await _playback.deleteFolder(path);
      return _json({
        'success': true,
        'path': path,
      });
    } catch (error) {
      print('Playback delete_folder failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Serve a downloaded MP4 for Flutter Web / media_kit playback.
  /// `GET /playback/media?job_id=...` (supports Range).
  Future<Response> _handlePlaybackMedia(Request request) async {
    final id = request.url.queryParameters['job_id'] ?? '';
    final job = id.isEmpty ? null : _downloads.job(id);
    if (job == null || !job.done || job.failed) {
      return _json({
        'success': false,
        'error': 'Media not ready',
      }, statusCode: 404);
    }
    final file = File(job.localPath);
    if (!file.existsSync()) {
      return _json({
        'success': false,
        'error': 'File missing',
      }, statusCode: 404);
    }

    final length = file.lengthSync();
    final rangeHeader = request.headers['range'];
    final headers = <String, Object>{
      'Content-Type': 'video/mp4',
      'Accept-Ranges': 'bytes',
      'Access-Control-Allow-Origin': '*',
      'Cache-Control': 'no-store',
    };

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring(6);
      final parts = spec.split('-');
      var start = int.tryParse(parts[0]) ?? 0;
      var end = parts.length > 1 && parts[1].isNotEmpty
          ? (int.tryParse(parts[1]) ?? (length - 1))
          : length - 1;
      if (start < 0) start = 0;
      if (end >= length) end = length - 1;
      if (start > end) {
        return Response(416, headers: headers);
      }
      final contentLength = end - start + 1;
      headers['Content-Range'] = 'bytes $start-$end/$length';
      headers['Content-Length'] = '$contentLength';
      return Response(
        206,
        body: file.openRead(start, end + 1),
        headers: headers,
      );
    }

    headers['Content-Length'] = '$length';
    return Response.ok(file.openRead(), headers: headers);
  }

  Future<Response> _handleConnect(Request request) async {
    try {
      if (_tcp.isConnected && _tcp.sessionToken != null) {
        return _json({
          'connected': true,
          'token': _tcp.sessionToken,
        });
      }

      await _tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
      final token = await _tcp.startSession();
      return _json({
        'connected': true,
        'token': token,
      });
    } catch (error) {
      print('Connect failed: $error');
      await _tcp.disconnect(sendStopSession: false);
      return _json({
        'connected': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handleDisconnect(Request request) async {
    try {
      await _tcp.disconnect(sendStopSession: true);
      _playback.clearCache();
      await _downloads.clearAll();
      return _json({'connected': false});
    } catch (error) {
      await _tcp.disconnect(sendStopSession: false);
      _playback.clearCache();
      await _downloads.clearAll();
      return _json({
        'connected': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Session / connection probe (used by ensure_running + Flutter connect UI).
  Future<Response> _handleSession(Request request) async {
    final connected = _tcp.isConnected && _tcp.sessionToken != null;
    return _json({
      'connected': connected,
      'token': _tcp.sessionToken,
    });
  }

  /// Device status via TCP msg_id 11 (`GET /device-status` only).
  Future<Response> _handleDeviceStatus(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }

      final now = DateTime.now();
      final last = _lastDeviceStatusAt;
      if (last != null && now.difference(last) < _deviceStatusMinInterval) {
        print(
          'HTTP GET /device-status suppressed '
          '(last query ${now.difference(last).inMilliseconds}ms ago)',
        );
        return _json({
          'success': false,
          'error': 'device-status rate limited',
          'retry_after_ms': _deviceStatusMinInterval.inMilliseconds,
        }, statusCode: 429);
      }

      print('HTTP GET /device-status → TCP msg_id 11');
      _lastDeviceStatusAt = now;
      final raw = await _tcp.queryDeviceStatus();
      return _json({
        'success': true,
        'data': {
          'brand': raw['brand'],
          'model': raw['model'],
          'fw_ver': raw['fw_ver'],
          'battery_level': raw['battery_level'],
          'total_storage': raw['total_storage'],
          'free_storage': raw['free_storage'],
          'usb_connect': raw['usb_connect'],
          'charging_status': raw['charging_status'],
        },
      });
    } catch (error) {
      print('Status failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handleRecordStart(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      await _tcp.startRecord();
      return _json({'success': true});
    } catch (error) {
      print('Record start failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handleRecordStop(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final raw = await _tcp.stopRecord();
      final param = raw['param'];
      return _json({
        'success': true,
        'param': param?.toString(),
      });
    } catch (error) {
      print('Record stop failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Set camera clock (msg_id 2). Body: `{ "param": "2026-08-06 17:42:33" }`.
  Future<Response> _handleSetCameraClock(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final body = jsonDecode(await request.readAsString());
      if (body is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object',
        }, statusCode: 400);
      }
      final param = '${body['param'] ?? ''}'.trim();
      if (param.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing param (e.g. "2026-08-06 17:42:33")',
        }, statusCode: 400);
      }
      print('POST /camera/clock param=$param');
      final raw = await _tcp.sendSetCameraClock(param);
      return _json({
        'success': true,
        'type': raw['type']?.toString() ?? 'camera_clock',
        'msg_id': raw['msg_id'] ?? BridgeConfig.setCameraClockMsgId,
      });
    } catch (error) {
      print('Set camera clock failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Window Adjust via TCP msg_id 2053.
  ///
  /// Body: `{ "param": "Adjust:Left" | "Adjust_Continuous:Left" |
  /// "Adjust_Continuous:Stop" | "Exit_Adjust:" }`.
  Future<Response> _handleAdjust(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }

      final rawBody = await request.readAsString();
      final decoded = rawBody.isEmpty ? <String, dynamic>{} : jsonDecode(rawBody);
      if (decoded is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object body',
        }, statusCode: 400);
      }
      final param = decoded['param']?.toString() ?? '';
      if (param.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing param',
        }, statusCode: 400);
      }

      final raw = await _tcp.sendWindowAdjust(param);
      return _json({
        'success': true,
        'param': raw['param']?.toString(),
      });
    } catch (error) {
      print('Adjust failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Server-Sent Events stream of Camera async notifications.
  Future<Response> _handleEvents(Request request) async {
    final outgoing = StreamController<List<int>>();
    StreamSubscription<Map<String, dynamic>>? sub;
    Timer? heartbeat;

    void writeSse(String payload) {
      if (outgoing.isClosed) return;
      outgoing.add(utf8.encode(payload));
    }

    sub = _tcp.notifications.listen(
      (map) {
        writeSse('data: ${jsonEncode(map)}\n\n');
      },
      onError: (Object error) {
        writeSse('event: error\ndata: ${jsonEncode({
              'error': error.toString(),
            })}\n\n');
      },
    );

    heartbeat = Timer.periodic(const Duration(seconds: 15), (_) {
      writeSse(': keepalive\n\n');
    });

    writeSse('event: ready\ndata: {"listening":true}\n\n');

    outgoing.onCancel = () async {
      heartbeat?.cancel();
      await sub?.cancel();
    };

    return Response.ok(
      outgoing.stream,
      headers: {
        'Content-Type': 'text/event-stream; charset=utf-8',
        'Cache-Control': 'no-cache',
        'Connection': 'keep-alive',
        'Access-Control-Allow-Origin': '*',
      },
    );
  }

  Future<Response> _handleOptions(Request request) async {
    return Response.ok('');
  }

  Middleware _corsMiddleware() {
    const headers = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Accept',
    };

    return (Handler inner) {
      return (Request request) async {
        if (request.method == 'OPTIONS') {
          return Response.ok('', headers: headers);
        }
        final response = await inner(request);
        return response.change(headers: headers);
      };
    };
  }

  Response _json(Map<String, dynamic> body, {int statusCode = 200}) {
    return Response(
      statusCode,
      body: jsonEncode(body),
      headers: const {'Content-Type': 'application/json'},
    );
  }
}

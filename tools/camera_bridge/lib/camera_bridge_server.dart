import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart'
    show CameraSessionHeartBeat;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import 'bridge_config.dart';
import 'camera_tcp_client.dart';
import 'known_camera_store.dart';
import 'playback_catalog_service.dart';
import 'playback_download_service.dart';
import 'windows_wlan.dart';

/// Offline cool-down for the every-10-flap RST window.
const int _flapWifiDownMs = BridgeConfig.afterSessionLostWaitMs;

class CameraBridgeServer {
  CameraBridgeServer({CameraTcpClient? tcpClient})
      : _tcp = tcpClient ?? CameraTcpClient() {
    _playback = PlaybackCatalogService(_tcp);
    _downloads = PlaybackDownloadService(_tcp);
    _heartBeat = CameraSessionHeartBeat(
      _tcp,
      onLost: (_) => _onSessionLost(reason: 'heartbeat'),
    );
    _tcp.onLinkLost = () {
      unawaited(_onSessionLost(reason: 'tcp_closed'));
    };
  }

  final CameraTcpClient _tcp;
  late final PlaybackCatalogService _playback;
  late final PlaybackDownloadService _downloads;
  late final CameraSessionHeartBeat _heartBeat;
  final KnownCameraStore _knownCameras = KnownCameraStore();
  HttpServer? _server;
  bool _handlingSessionLost = false;
  bool _connectInFlight = false;
  /// Successful Connects that joined Wi‑Fi from disconnected (flap stress).
  /// Every 10th success, the next flap Connect needs a preemptive cool-down —
  /// otherwise :7878 accept-then-RST until a long reassociate (seen as "round 11").
  int _flapReconnectSuccesses = 0;

  /// Set by E2E via `POST /e2e/round` so console logs are easy to correlate.
  int? _e2eRound;
  int? _e2eTotal;

  /// Prefix Bridge console lines with `[e2e N/M]` while an E2E round is active.
  void _log(Object? message) {
    final round = _e2eRound;
    final total = _e2eTotal;
    if (round != null) {
      print('[e2e $round/${total ?? '?'}] $message');
    } else {
      print(message);
    }
  }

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
      ..get('/wifi', _handleWifiStatus)
      ..post('/wifi/reconnect', _handleWifiReconnect)
      ..get('/device-status', _handleDeviceStatus)
      ..post('/record/start', _handleRecordStart)
      ..post('/record/stop', _handleRecordStop)
      ..post('/camera/clock', _handleSetCameraClock)
      ..post('/adjust', _handleAdjust)
      ..post('/settings/enter', _handleSettingsEnter)
      ..post('/settings/exit', _handleSettingsExit)
      ..get('/settings', _handleSettingsGet)
      ..get('/settings/options', _handleSettingsOptions)
      ..post('/settings', _handleSettingsSet)
      ..post('/playback/enter', _handlePlaybackEnter)
      ..post('/playback/exit', _handlePlaybackExit)
      ..post('/camera/ensure_prerecording', _handleEnsurePrerecording)
      ..get('/camera/state', _handleCameraState)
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
      ..post('/e2e/round', _handleE2eRound)
      ..post('/debug/notify', _handleDebugNotify)
      ..get('/debug/sse_probe', _handleSseProbePage)
      ..options('/<path|.*>', _handleOptions);

    final handler = const Pipeline()
        .addMiddleware(_corsMiddleware())
        .addMiddleware(logRequests())
        .addHandler(router.call);

    _server = await shelf_io.serve(handler, bindAddress, port);
    _log('Camera Bridge Started');
    _log('Listening on http://127.0.0.1:$port');
  }

  Future<void> stop() async {
    _heartBeat.stop();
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
      return _json({
        'success': true,
        'state': _tcp.operatingState ?? 'idle',
      });
    } catch (error) {
      _log('Playback enter failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'state': _tcp.operatingState,
      }, statusCode: 500);
    }
  }

  Future<Response> _handlePlaybackExit(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      await _playback.exit();
      return _json({
        'success': true,
        'state': _tcp.operatingState ?? 'prerecording',
      });
    } catch (error) {
      _log('Playback exit failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'state': _tcp.operatingState,
      }, statusCode: 500);
    }
  }

  /// Leave FolderList / idle so Record & Window Adjust are safe.
  Future<Response> _handleEnsurePrerecording(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      await _playback.ensurePrerecording();
      return _json({
        'success': true,
        'state': _tcp.operatingState ?? 'prerecording',
      });
    } catch (error) {
      _log('ensure_prerecording failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'state': _tcp.operatingState,
      }, statusCode: 500);
    }
  }

  Future<Response> _handleCameraState(Request request) async {
    return _json({
      'success': true,
      'state': _tcp.operatingState,
      'playback_entered': _playback.isEntered,
      'connected': _tcp.isConnected && _tcp.sessionToken != null,
    });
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
      _log(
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
        'listing_complete': _playback.lastListingComplete,
        'listed_total': _playback.lastListedTotal,
        'partial': !_playback.lastListingComplete,
      });
    } catch (error) {
      _log('Playback index failed: $error');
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
      _log('GET /playback/thumb path=$path meta=$withMeta');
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
      _log('Playback thumb failed: $error');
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
      _log('GET /playback/bench count=$count');
      final sw = Stopwatch()..start();
      final result = await _playback.runTimingBench(count: count.clamp(1, 40));
      sw.stop();
      result['wall_ms'] = sw.elapsedMilliseconds;
      return _json(result);
    } catch (error) {
      _log('Playback bench failed: $error');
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
      _log(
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
      _log('Playback videos failed: $error');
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
      _log('POST /playback/download path=$path');
      final job = await _downloads.start(path);
      return _json({
        'success': true,
        ...job.toJson(),
      });
    } catch (error) {
      _log('Playback download start failed: $error');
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
      _log('POST /playback/delete path=$path');
      await _playback.deleteVideo(path);
      await _downloads.purgeLocal(path);
      return _json({
        'success': true,
        'path': path,
      });
    } catch (error) {
      _log('Playback delete failed: $error');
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
      _log('POST /playback/delete_folder path=$path');
      await _playback.deleteFolder(path);
      return _json({
        'success': true,
        'path': path,
      });
    } catch (error) {
      _log('Playback delete_folder failed: $error');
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
    if (_connectInFlight) {
      return _json({
        'connected': false,
        'error': 'Connect already in progress',
      }, statusCode: 409);
    }
    _connectInFlight = true;
    try {
      // Let session-lost teardown finish before we open a new socket.
      for (var i = 0; i < 40 && _handlingSessionLost; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      if (_tcp.isConnected && _tcp.sessionToken != null) {
        // Session may already exist (e.g. App reconnect) — keep Heart_Beat alive.
        if (!_heartBeat.isRunning) {
          _heartBeat.start();
        }
        return _json({
          'connected': true,
          'token': _tcp.sessionToken,
          'state': _tcp.operatingState,
        });
      }

      // Cancel any leftover Heart_Beat / half-open socket before a new attempt.
      _heartBeat.stop();
      await _tcp.disconnect(sendStopSession: false);

      final known = _knownCameras.load();
      final host = (known?.commandIp.isNotEmpty ?? false)
          ? known!.commandIp
          : BridgeConfig.commandIp;
      final port = known?.commandPort ?? BridgeConfig.commandPort;

      // --- Connect order ---
      // 1) Already on camera Wi‑Fi? skip join
      // 2) Else join remembered SSID + wait DHCP
      // 3) Settle L3 briefly, then START_SESSION (retry on peer RST)
      //
      // After many Wi‑Fi flaps, Windows often reports SSID+DHCP ready while the
      // first TCP handshakes to :7878 still fail. Also: every 10 flap reconnects
      // the next Connect needs a longer offline cool-down — do that BEFORE the
      // first join (never join→immediate netsh disconnect; camera logs that as
      // MICRO_AP_STA_DEAUTH right after STA connect).
      final wifiBefore = Platform.isWindows ? await WindowsWlan.status() : null;
      final alreadyOnCameraWifi = known != null &&
          wifiBefore != null &&
          wifiBefore.connected &&
          (wifiBefore.ssid ?? '').toLowerCase() == known.ssid.toLowerCase();

      if (alreadyOnCameraWifi) {
        _log(
          'Connect: step1 Wi‑Fi OK (already on ${known!.ssid}) — '
          'will settle then START_SESSION',
        );
      } else {
        _log(
          'Connect: step1 Wi‑Fi not on camera AP '
          '(now=${wifiBefore?.ssid ?? '(none)'}) — joining…',
        );
      }

      final wifiError = await _joinKnownWifiIfNeeded(known);
      if (wifiError != null) {
        return _json({
          'connected': false,
          'error': wifiError,
        }, statusCode: 500);
      }

      // SSID "connected" is not enough — need a camera-subnet DHCP address.
      // Do NOT TCP-probe :7878 (single command socket).
      final joinedFresh = !alreadyOnCameraWifi;
      if (alreadyOnCameraWifi && await _hasSubnetClientIp(host)) {
        _log('Connect: step2 client IP ready (already on AP)');
      } else {
        _log('Connect: step2 waiting for camera-subnet client IP…');
        await _waitForCameraNetwork(host: host, port: port);
      }

      // Always settle after Wi‑Fi/DHCP.
      final settleMs = joinedFresh ? 2000 : 1500;
      _log('Connect: step2b L3 settle ${settleMs}ms before TCP');
      await Future<void>.delayed(Duration(milliseconds: settleMs));

      // Wi‑Fi ready → START_SESSION (retry if peer RST mid-handshake).
      //
      // Round-11 evidence: accept-then-RST persists through 2× adapter reset while
      // client IP stays stuck (e.g. .6). Spamming 5s soft rejoins burned ~2min.
      // Ladder: TCP-wait → soft+DHCP → adapter reset×2 → long cool-downs.
      int? token;
      Object? lastError;
      const maxAttempts = 12;
      var immediateCloseStreak = 0;
      var adapterResets = 0;
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          _log(
            'Connect: step3 TCP+START_SESSION $host:$port '
            '(attempt $attempt/$maxAttempts)',
          );
          await _tcp.connect(host, port);
          _log('Connect: TCP up — sending START_SESSION now');
          token = await _tcp.startSession();
          lastError = null;
          break;
        } catch (error) {
          lastError = error;
          _log(
            'Connect TCP/session attempt $attempt/$maxAttempts failed: $error',
          );
          await _tcp.disconnect(sendStopSession: false);
          final errText = '$error';
          final immediateClose =
              errText.contains('closed_immediately_after_accept') ||
                  errText.contains('no_socket_before_start_session');
          final interrupted = immediateClose ||
              errText.contains('TCP link dropped') ||
              errText.contains('TCP force dropped') ||
              errText.contains('tcp_closed') ||
              errText.contains('START_SESSION failed') ||
              errText.contains('SocketException');
          if (immediateClose) {
            immediateCloseStreak++;
          } else {
            immediateCloseStreak = 0;
          }
          if (attempt < maxAttempts) {
            if (immediateClose &&
                known != null &&
                known.ssid.isNotEmpty &&
                Platform.isWindows) {
              // 1) First RST: stay on Wi‑Fi — avoid churn that can prolong the window.
              if (immediateCloseStreak == 1) {
                _log(
                  'Connect: closed_immediately streak=1 — '
                  'TCP retry wait 4000ms (stay on Wi‑Fi)',
                );
                await Future<void>.delayed(const Duration(milliseconds: 4000));
                continue;
              }

              var resetAdapter = false;
              var renewDhcp = true;
              late final int downMs;
              if (immediateCloseStreak == 2) {
                downMs = 8000;
              } else if (adapterResets < 2) {
                resetAdapter = true;
                adapterResets++;
                downMs = BridgeConfig.afterSessionLostWaitMs;
              } else {
                // Soft 5s loops after two resets did not help — long cool only.
                downMs = 20000;
              }

              final beforeIp = await _cameraSubnetClientIp(host);
              _log(
                'Connect: closed_immediately streak=$immediateCloseStreak — '
                'Wi‑Fi reassociate'
                '${resetAdapter ? ' + adapter reset' : ''}'
                '${renewDhcp ? ' + DHCP renew' : ''} '
                '(down ${downMs}ms, clientIp=$beforeIp)',
              );
              await _forceWifiReassociate(
                ssid: known.ssid,
                host: host,
                port: port,
                downMs: downMs,
                resetAdapter: resetAdapter,
                renewDhcp: renewDhcp,
              );
              final afterIp = await _cameraSubnetClientIp(host);
              _log('Connect: after recovery clientIp $beforeIp → $afterIp');
              continue;
            }

            final backoffMs = interrupted ? (1500 * attempt) : (800 * attempt);
            _log(
              'Connect retry in ${backoffMs}ms '
              '(interrupted=$interrupted streak=$immediateCloseStreak)',
            );
            await Future<void>.delayed(Duration(milliseconds: backoffMs));
            if (!await _hasSubnetClientIp(host)) {
              await _waitForCameraNetwork(
                host: host,
                port: port,
                timeout: const Duration(seconds: 8),
              );
            } else {
              await Future<void>.delayed(const Duration(milliseconds: 500));
            }
            continue;
          }
        }
      }
      if (token == null) {
        throw lastError ?? StateError('Connect failed');
      }

      // Fresh session is in live/prerecording — Record/Adjust are safe.
      _tcp.setOperatingState('prerecording');
      // Do not send FolderList_Exit on a brand-new session (not entered).
      _playback.clearCache();

      // Start Heart_Beat only after session is fully up.
      _heartBeat.start();

      if (joinedFresh) {
        _flapReconnectSuccesses++;
        _log(
          'Connect: flap reconnect success #$_flapReconnectSuccesses',
        );
      }

      await _rememberAfterConnect(
        commandIp: host,
        commandPort: port,
        displayName: known?.displayName ?? 'Camera-X1',
      );

      return _json({
        'connected': true,
        'token': token,
        'state': _tcp.operatingState,
        'command_ip': host,
      });
    } catch (error) {
      _log('Connect failed: $error');
      _heartBeat.stop();
      await _tcp.disconnect(sendStopSession: false);
      return _json({
        'connected': false,
        'error': error.toString(),
      }, statusCode: 500);
    } finally {
      _connectInFlight = false;
    }
  }

  /// No Heart_Beat ACK (or TCP dead): tear down session and notify App via SSE.
  Future<void> _onSessionLost({required String reason}) async {
    if (_handlingSessionLost) return;
    _handlingSessionLost = true;
    _heartBeat.stop();
    try {
      // Notify App first (while SSE clients are still attached to this session).
      _log('Session lost ($reason) — SSE connection_lost');
      _tcp.injectNotification({
        'msg_id': 7,
        'type': 'connection_lost',
        'param': reason,
      });
      // Brief yield so SSE fan-out can flush before we tear down.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // Link is already dead — skip FolderList_Exit (would only fight reconnect).
      if (_tcp.isConnected && _tcp.sessionToken != null) {
        try {
          await _playback.exit();
        } catch (_) {}
      }
      // Camera may already have dropped us — skip STOP_SESSION.
      await _tcp.disconnect(sendStopSession: false);
      _tcp.setOperatingState(null);
      _playback.clearCache();
      await _downloads.clearAll();
      _log('Session cleared after connection_lost ($reason)');
    } finally {
      _handlingSessionLost = false;
    }
  }

  /// Drop Wi‑Fi, wait, rejoin remembered SSID, wait for DHCP.
  Future<void> _forceWifiReassociate({
    required String ssid,
    required String host,
    required int port,
    int downMs = _flapWifiDownMs,
    bool resetAdapter = false,
    bool renewDhcp = false,
  }) async {
    if (resetAdapter) {
      await _resetWlanAdapter();
    } else {
      final disc = await WindowsWlan.disconnect();
      _log('Connect: netsh disconnect: ${disc.message}');
    }
    _log('Connect: staying disconnected ${downMs}ms before rejoin');
    await Future<void>.delayed(Duration(milliseconds: downMs));
    final join = await WindowsWlan.connectProfile(ssid);
    _log('Connect: netsh reconnect: ${join.message}');
    await WindowsWlan.waitForSsid(
      ssid,
      timeout: const Duration(seconds: 25),
    );
    await _waitForCameraNetwork(
      host: host,
      port: port,
      timeout: const Duration(seconds: 20),
    );
    if (renewDhcp) {
      final before = await _cameraSubnetClientIp(host);
      await _renewWlanDhcp();
      await _waitForCameraNetwork(
        host: host,
        port: port,
        timeout: const Duration(seconds: 20),
      );
      final after = await _cameraSubnetClientIp(host);
      _log('Connect: DHCP renew clientIp $before → $after');
      try {
        await Process.run('arp', ['-d', host], runInShell: true);
      } catch (_) {}
    }
    final settleMs = resetAdapter ? 3000 : 2000;
    _log('Connect: post-reassociate settle ${settleMs}ms');
    await Future<void>.delayed(Duration(milliseconds: settleMs));
  }

  /// Force Windows to drop/renew the WLAN DHCP lease (may change .42.x client IP).
  Future<void> _renewWlanDhcp() async {
    if (!Platform.isWindows) return;
    try {
      _log('Connect: ipconfig /release WLAN');
      await Process.run('ipconfig', ['/release', 'WLAN'], runInShell: true);
      await Future<void>.delayed(const Duration(seconds: 1));
      _log('Connect: ipconfig /renew WLAN');
      await Process.run('ipconfig', ['/renew', 'WLAN'], runInShell: true);
    } catch (error) {
      _log('Connect: DHCP renew failed: $error');
    }
  }

  /// Disable/enable the WLAN interface to clear driver association state.
  Future<void> _resetWlanAdapter() async {
    if (!Platform.isWindows) return;
    try {
      _log('Connect: disabling WLAN interface');
      await Process.run(
        'netsh',
        ['interface', 'set', 'interface', 'name=WLAN', 'admin=disabled'],
        runInShell: true,
      );
      await Future<void>.delayed(const Duration(seconds: 2));
      _log('Connect: enabling WLAN interface');
      await Process.run(
        'netsh',
        ['interface', 'set', 'interface', 'name=WLAN', 'admin=enabled'],
        runInShell: true,
      );
      await Future<void>.delayed(const Duration(seconds: 3));
    } catch (error) {
      _log('Connect: WLAN adapter reset failed: $error');
      final disc = await WindowsWlan.disconnect();
      _log('Connect: fallback netsh disconnect: ${disc.message}');
    }
  }

  /// Returns an error message if join was required and failed; otherwise null.
  Future<String?> _joinKnownWifiIfNeeded(KnownCamera? known) async {
    if (known == null || known.ssid.isEmpty) return null;
    if (!Platform.isWindows) return null;

    final already = await WindowsWlan.status();
    if (already.connected &&
        (already.ssid ?? '').toLowerCase() == known.ssid.toLowerCase()) {
      _log('Wi‑Fi already on ${known.ssid}');
      return null;
    }

    _log('Connect: joining remembered Wi‑Fi ${known.ssid}');
    final req = await WindowsWlan.connectProfile(known.ssid);
    if (!req.ok) {
      // netsh sometimes returns non-zero while association still starts —
      // keep waiting for SSID before giving up.
      _log('netsh connect returned: ${req.message} (will still wait for SSID)');
    }
    final joined = await WindowsWlan.waitForSsid(
      known.ssid,
      timeout: const Duration(seconds: 25),
    );
    if (!joined) {
      return 'Timed out joining Wi‑Fi "${known.ssid}". '
          'Connect manually in Windows, then tap Connect again.'
          '${req.ok ? '' : ' Detail: ${req.message}'}';
    }
    // L3 readiness is handled by [_waitForCameraNetwork] (DHCP only).
    return null;
  }

  /// Wait until this PC has a camera-subnet client IP (DHCP ready).
  ///
  /// Intentionally does **not** open :7878 — a probe socket can occupy the
  /// camera's only command connection and break the following START_SESSION.
  Future<void> _waitForCameraNetwork({
    required String host,
    required int port,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final end = DateTime.now().add(timeout);
    var n = 0;
    while (DateTime.now().isBefore(end)) {
      n++;
      final hasIp = await _hasSubnetClientIp(host);
      _log('Connect readiness #$n clientIp=$hasIp (host=$host)');
      if (hasIp) {
        // Fresh DHCP: give Windows a moment before TCP to the camera.
        await Future<void>.delayed(const Duration(milliseconds: 800));
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    throw StateError(
      'No client IP on camera subnet for $host within '
      '${timeout.inSeconds}s — still joining Wi‑Fi / waiting for DHCP?',
    );
  }

  Future<bool> _hasSubnetClientIp(String host) async {
    return await _cameraSubnetClientIp(host) != null;
  }

  /// This PC's IPv4 on the camera subnet (not the camera/gateway [host] itself).
  Future<String?> _cameraSubnetClientIp(String host) async {
    final dot = host.lastIndexOf('.');
    if (dot <= 0) return null;
    final prefix = host.substring(0, dot + 1);
    try {
      final ifaces = await NetworkInterface.list(
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith(prefix) && ip != host) return ip;
        }
      }
    } catch (error) {
      _log('Subnet IP check failed: $error');
    }
    return null;
  }

  Future<void> _rememberAfterConnect({
    required String commandIp,
    required int commandPort,
    required String displayName,
  }) async {
    try {
      final wlan = await WindowsWlan.status();
      final ssid = wlan.ssid?.trim() ?? '';
      if (ssid.isEmpty) {
        _log('Known camera: skip save — no current SSID');
        return;
      }
      await _knownCameras.save(
        KnownCamera(
          ssid: ssid,
          commandIp: commandIp,
          commandPort: commandPort,
          displayName: displayName,
          savedAt: DateTime.now(),
        ),
      );
    } catch (error) {
      _log('Known camera save failed: $error');
    }
  }

  /// Wi‑Fi + remembered camera for Connect UI.
  Future<Response> _handleWifiStatus(Request request) async {
    final known = _knownCameras.load();
    final wlan = await WindowsWlan.status();
    final currentSsid = wlan.ssid;
    final onCameraWifi = known != null &&
        currentSsid != null &&
        currentSsid.toLowerCase() == known.ssid.toLowerCase() &&
        wlan.connected;

    // Never TCP-probe the command port from /wifi — Connect owns that socket.
    // Probing here races START_SESSION and causes "Camera link interrupted".
    final reachable = _tcp.isConnected && _tcp.sessionToken != null;

    return _json({
      'success': true,
      'platform': Platform.operatingSystem,
      'current_ssid': currentSsid,
      'wifi_connected': wlan.connected,
      'on_camera_wifi': onCameraWifi,
      'camera_reachable': reachable,
      'session_connected': reachable,
      'known': known?.toJson(),
    });
  }

  /// Rejoin the saved camera SSID (Windows profile must already exist).
  Future<Response> _handleWifiReconnect(Request request) async {
    final known = _knownCameras.load();
    if (known == null || known.ssid.isEmpty) {
      return _json({
        'success': false,
        'error':
            'No remembered camera Wi‑Fi yet. Connect manually once, then try again.',
      }, statusCode: 400);
    }

    final error = await _joinKnownWifiIfNeeded(known);
    if (error != null) {
      return _json({
        'success': false,
        'error': error,
        'ssid': known.ssid,
      }, statusCode: 500);
    }

    // Subnet IP only — do not open :7878 (same race as Connect).
    final reachable = await _hasSubnetClientIp(known.commandIp);
    return _json({
      'success': true,
      'ssid': known.ssid,
      'camera_reachable': reachable,
      'known': known.toJson(),
    });
  }

  Future<Response> _handleDisconnect(Request request) async {
    _heartBeat.stop();
    try {
      try {
        await _playback.exit();
      } catch (_) {}
      await _tcp.disconnect(sendStopSession: true);
      _tcp.setOperatingState(null);
      _playback.clearCache();
      await _downloads.clearAll();
      return _json({'connected': false});
    } catch (error) {
      await _tcp.disconnect(sendStopSession: false);
      _tcp.setOperatingState(null);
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

      _log('HTTP GET /device-status → TCP msg_id 11');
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
          'camera_state': raw['camera_state'] ?? raw['cameraState'],
        },
      });
    } catch (error) {
      _log('Status failed: $error');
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
      final raw = await _tcp.startRecord();
      final event = raw['event'];
      return _json({
        'success': true,
        if (event is Map) 'event': event,
      });
    } catch (error) {
      _log('Record start failed: $error');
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
      // New clip must appear on next /playback/index — drop 30s LS cache.
      _playback.invalidateListing();
      final response = raw['response'];
      final event = raw['event'];
      final param = event is Map
          ? event['param']
          : (response is Map ? response['param'] : null);
      return _json({
        'success': true,
        'param': param?.toString(),
        if (event is Map) 'event': event,
      });
    } catch (error) {
      _log('Record stop failed: $error');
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
      _log('POST /camera/clock param=$param');
      final raw = await _tcp.sendSetCameraClock(param);
      return _json({
        'success': true,
        'type': raw['type']?.toString() ?? 'camera_clock',
        'msg_id': raw['msg_id'] ?? BridgeConfig.setCameraClockMsgId,
      });
    } catch (error) {
      _log('Set camera clock failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Window Adjust via TCP msg_id 2053.
  ///
  /// Body: `{ "param": "Adjust:Enter" | "Adjust:Exit" | "Adjust:Left" |
  /// "Adjust_Continuous:Left" | "Adjust_Continuous:Stop" }`.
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
      _log('Adjust failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  Future<Response> _handleSettingsEnter(Request request) async {
    final sw = Stopwatch()..start();
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final raw = await _tcp.sendSettingsMenu('Menu_Enter');
      // Must see idle before any later Menu_Exit.
      await _tcp.waitForStateChange(
        'idle',
        timeout: const Duration(seconds: 10),
      );
      sw.stop();
      _log(
        'Settings enter ok in ${sw.elapsedMilliseconds}ms '
        '(state=${_tcp.operatingState})',
      );
      return _json({
        'success': true,
        'param': raw['param']?.toString(),
        'state': _tcp.operatingState ?? 'idle',
        'elapsed_ms': sw.elapsedMilliseconds,
      });
    } catch (error) {
      sw.stop();
      _log('Settings enter failed after ${sw.elapsedMilliseconds}ms: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'state': _tcp.operatingState,
        'elapsed_ms': sw.elapsedMilliseconds,
      }, statusCode: 500);
    }
  }

  Future<Response> _handleSettingsExit(Request request) async {
    final sw = Stopwatch()..start();
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      // Never Menu_Exit until camera notified idle after Menu_Enter.
      await _tcp.ensureIdleBeforeExit();
      final raw = await _tcp.sendSettingsMenu('Menu_Exit');
      await _tcp.waitForStateChange(
        'prerecording',
        timeout: const Duration(seconds: 10),
      );
      sw.stop();
      _log(
        'Settings exit ok in ${sw.elapsedMilliseconds}ms '
        '(state=${_tcp.operatingState})',
      );
      return _json({
        'success': true,
        'param': raw['param']?.toString(),
        'state': _tcp.operatingState ?? 'prerecording',
        'elapsed_ms': sw.elapsedMilliseconds,
      });
    } catch (error) {
      sw.stop();
      _log('Settings exit failed after ${sw.elapsedMilliseconds}ms: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'state': _tcp.operatingState,
        'elapsed_ms': sw.elapsedMilliseconds,
      }, statusCode: 500);
    }
  }

  /// Current settings (msg_id 2049).
  Future<Response> _handleSettingsGet(Request request) async {
    final sw = Stopwatch()..start();
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final raw = await _tcp.getCameraSettings();
      final settings = _parseSettingsParam(raw['param']);
      sw.stop();
      _log(
        'Settings get ok in ${sw.elapsedMilliseconds}ms count=${settings.length}',
      );
      return _json({
        'success': true,
        'settings': settings,
        'elapsed_ms': sw.elapsedMilliseconds,
      });
    } catch (error) {
      sw.stop();
      _log('Settings get failed after ${sw.elapsedMilliseconds}ms: $error');
      return _json({
        'success': false,
        'error': error.toString(),
        'elapsed_ms': sw.elapsedMilliseconds,
      }, statusCode: 500);
    }
  }

  /// Options for one key (msg_id 2050). Query: `?key=Target`.
  Future<Response> _handleSettingsOptions(Request request) async {
    try {
      if (!_tcp.isConnected || _tcp.sessionToken == null) {
        return _json({
          'success': false,
          'error': 'Not connected — call POST /connect first',
        }, statusCode: 400);
      }
      final key = (request.url.queryParameters['key'] ?? '').trim();
      if (key.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing key query param',
        }, statusCode: 400);
      }
      final raw = await _tcp.getSettingOptions(key);
      final optionsRaw = raw['options'];
      final options = <String>[];
      if (optionsRaw is List) {
        for (final item in optionsRaw) {
          final label = _settingOptionLabel('$item');
          if (label.isNotEmpty) options.add(label);
        }
      }
      return _json({
        'success': true,
        'key': raw['param']?.toString() ?? key,
        'have_icon': raw['have_icon']?.toString(),
        'options': options,
      });
    } catch (error) {
      _log('Settings options failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Apply one setting (msg_id 2052). Body: `{ "key": "Target", "value": "Clays" }`.
  Future<Response> _handleSettingsSet(Request request) async {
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
      final key = decoded['key']?.toString().trim() ?? '';
      final value = decoded['value']?.toString() ?? '';
      if (key.isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing key',
        }, statusCode: 400);
      }
      await _tcp.setCameraSetting(key, value);
      return _json({
        'success': true,
        'key': key,
        'value': value,
      });
    } catch (error) {
      _log('Settings set failed: $error');
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Camera 2049 `param` is a list of single-key maps.
  List<Map<String, String>> _parseSettingsParam(Object? raw) {
    if (raw is! List) return const [];
    final out = <Map<String, String>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      if (item.isEmpty) continue;
      final entry = item.entries.first;
      out.add({
        'key': '${entry.key}',
        'value': '${entry.value}'.trimRight(),
      });
    }
    return out;
  }

  /// `Clays:/tmp/FL0/icon_clay.png` → `Clays` (icons ignored for now).
  String _settingOptionLabel(String raw) {
    final text = raw.trim();
    final sep = text.indexOf(':/');
    if (sep > 0) return text.substring(0, sep).trim();
    return text;
  }

  /// E2E: tag console output with the current Wi‑Fi-drop round.
  ///
  /// Body: `{"round":11,"total":20}` — or `{"round":null}` to clear.
  Future<Response> _handleE2eRound(Request request) async {
    try {
      final raw = await request.readAsString();
      final decoded = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw);
      if (decoded is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object body',
        }, statusCode: 400);
      }
      final map = Map<String, dynamic>.from(decoded);
      final roundRaw = map['round'];
      if (roundRaw == null) {
        _e2eRound = null;
        _e2eTotal = null;
        print('========== E2E round cleared ==========');
        return _json({'success': true, 'round': null, 'total': null});
      }
      final round = roundRaw is int
          ? roundRaw
          : int.tryParse('$roundRaw');
      if (round == null || round < 1) {
        return _json({
          'success': false,
          'error': 'round must be a positive integer',
        }, statusCode: 400);
      }
      final totalRaw = map['total'];
      final total = totalRaw == null
          ? null
          : (totalRaw is int ? totalRaw : int.tryParse('$totalRaw'));
      _e2eRound = round;
      _e2eTotal = total;
      print('');
      print(
        '========== E2E Wi‑Fi drop round $round/${total ?? '?'} ==========',
      );
      print('');
      return _json({
        'success': true,
        'round': round,
        'total': total,
      });
    } catch (error) {
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Diagnostics only: inject a fake camera notification (same fan-out as TCP).
  ///
  /// Prefer `{"type":"debug_ping","param":"ok"}` for health checks.
  /// `battery_change` updates Bridge battery cache — avoid in automatic probes.
  Future<Response> _handleDebugNotify(Request request) async {
    try {
      final raw = await request.readAsString();
      final decoded = raw.isEmpty ? null : jsonDecode(raw);
      if (decoded is! Map) {
        return _json({
          'success': false,
          'error': 'Expected JSON object body',
        }, statusCode: 400);
      }
      final map = Map<String, dynamic>.from(decoded);
      if ('${map['type'] ?? ''}'.trim().isEmpty) {
        return _json({
          'success': false,
          'error': 'Missing type',
        }, statusCode: 400);
      }
      map.putIfAbsent('msg_id', () => 7);
      _log('DEBUG inject notify → $map');
      _tcp.injectNotification(map);
      return _json({
        'success': true,
        'injected': map,
        'last_battery_level': _tcp.lastBatteryLevel,
      });
    } catch (error) {
      return _json({
        'success': false,
        'error': error.toString(),
      }, statusCode: 500);
    }
  }

  /// Plain-browser EventSource probe (same origin as Bridge — no CORS noise).
  Future<Response> _handleSseProbePage(Request request) async {
    final file = File('sse_probe.html');
    if (!await file.exists()) {
      return Response.notFound('sse_probe.html missing next to bridge cwd');
    }
    return Response.ok(
      await file.readAsString(),
      headers: {'Content-Type': 'text/html; charset=utf-8'},
    );
  }

  /// Server-Sent Events stream of Camera async notifications.
  ///
  /// Uses [Request.hijack] so chunks are written directly to the socket.
  /// Returning `Response.ok(StreamController.stream)` via shelf_io was observed
  /// to send headers only and never flush SSE body bytes (IO/EventSource both
  /// saw 0 data frames) — which broke Flutter battery/live notify delivery.
  Future<Response> _handleEvents(Request request) async {
    final clientId = DateTime.now().millisecondsSinceEpoch;
    _log('SSE client connected id=$clientId');

    request.hijack((channel) {
      final sink = channel.sink;
      StreamSubscription<Map<String, dynamic>>? sub;
      StreamSubscription<List<int>>? hijackSub;
      Timer? heartbeat;
      var closed = false;

      void writeSse(String payload) {
        if (closed) return;
        try {
          sink.add(utf8.encode(payload));
        } catch (error) {
          _log('SSE write failed id=$clientId: $error');
        }
      }

      void cleanup() {
        if (closed) return;
        closed = true;
        _log('SSE client disconnected id=$clientId');
        heartbeat?.cancel();
        final notif = sub;
        final hijack = hijackSub;
        if (notif != null) unawaited(notif.cancel());
        if (hijack != null) unawaited(hijack.cancel());
        try {
          sink.close();
        } catch (_) {}
      }

      // Full HTTP response — hijack owns the connection.
      sink.add(
        utf8.encode(
          'HTTP/1.1 200 OK\r\n'
          'Content-Type: text/event-stream; charset=utf-8\r\n'
          'Cache-Control: no-cache\r\n'
          'Connection: keep-alive\r\n'
          'Access-Control-Allow-Origin: *\r\n'
          'Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n'
          'Access-Control-Allow-Headers: Content-Type, Accept\r\n'
          '\r\n',
        ),
      );

      writeSse('event: ready\ndata: {"listening":true}\n\n');

      // No battery catch-up here: initial level comes from msg_id 11 on Home
      // enter. Catch-up used a cached value that debug injects could poison.

      sub = _tcp.notifications.listen(
        (map) {
          final type = '${map['type'] ?? ''}';
          if (type == 'battery_change') {
            _log(
              'SSE → client $clientId battery_change param=${map['param']}',
            );
          }
          writeSse('data: ${jsonEncode(map)}\n\n');
        },
        onError: (Object error) {
          writeSse(
            'event: error\ndata: ${jsonEncode({
                  'error': error.toString(),
                })}\n\n',
          );
        },
      );

      heartbeat = Timer.periodic(const Duration(seconds: 15), (_) {
        writeSse(': keepalive\n\n');
      });

      hijackSub = channel.stream.listen(
        (_) {},
        onDone: cleanup,
        onError: (_) => cleanup(),
        cancelOnError: true,
      );
    });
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

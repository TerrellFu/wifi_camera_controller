import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../config/camera_config.dart';
import '../platform/device_wifi.dart';
import '../data/playback_memory_cache.dart';
import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';
import '../models/wifi_connect_status.dart';
import 'camera_service.dart';

/// On-device Session + Status via [CameraTcpClient] (no Windows Camera Bridge).
///
/// Phone joins the camera AP in system Wi‑Fi settings; Connect = TCP START_SESSION.
class ProtocolCameraService implements CameraService {
  ProtocolCameraService({CameraTcpClient? tcp})
      : _tcp = tcp ?? CameraTcpClient() {
    _playback = PlaybackCatalogService(_tcp);
    _downloads = PlaybackDownloadService(_tcp);
    _heartBeat = CameraSessionHeartBeat(_tcp, onLost: _onSessionLost);
    _tcp.onLinkLost = () {
      unawaited(_onSessionLost(StateError('TCP link dropped')));
    };
  }

  final CameraTcpClient _tcp;
  late final PlaybackCatalogService _playback;
  late final PlaybackDownloadService _downloads;
  late final CameraSessionHeartBeat _heartBeat;

  bool _connectInFlight = false;
  bool _handlingSessionLost = false;
  String? _cachedCameraSsid;

  CameraModel _camera = CameraModel(
    id: 'camera-x1',
    name: 'Camera-X1',
    ip: CameraConfig.commandIp,
    connectionStatus: CameraConnectionStatus.disconnected,
    battery: 0,
    storage: '--',
    wifiSignal: '--',
    temperature: 0,
  );

  /// Shared with [ProtocolCameraEventService].
  CameraTcpClient get tcp => _tcp;

  /// Set by the latest [getPlaybackIndex] (`listing_complete`).
  bool lastPlaybackIndexComplete = true;

  @override
  bool? get playbackIndexListingComplete => lastPlaybackIndexComplete;

  int? get sessionToken => _tcp.sessionToken;

  @override
  Future<WifiConnectStatus> getWifiStatus() async {
    // Phone joins the camera AP in system settings; App does not drive Wi‑Fi.
    final session = _tcp.isConnected && _tcp.sessionToken != null;
    final clientIp = _tcp.localClientIp;
    final onSubnet = clientIp != null &&
        clientIp.startsWith('192.168.42.') &&
        clientIp != CameraConfig.commandIp;
    final liveSsid = await DeviceWifi.currentSsid();
    var ssid = liveSsid;
    if (ssid != null && ssid.isNotEmpty && (onSubnet || session)) {
      await _rememberCameraSsid(ssid);
    } else if ((ssid == null || ssid.isEmpty) && (onSubnet || session)) {
      ssid = await _loadRememberedCameraSsid();
    }
    return WifiConnectStatus(
      platform: Platform.operatingSystem,
      currentSsid: ssid,
      wifiConnected: session || onSubnet || (liveSsid != null && liveSsid.isNotEmpty),
      onCameraWifi: session || onSubnet,
      cameraReachable: session || onSubnet,
      sessionConnected: session,
      known: KnownCameraInfo(
        ssid: ssid ?? '',
        commandIp: CameraConfig.commandIp,
        commandPort: CameraConfig.commandPort,
        displayName: _camera.name,
      ),
    );
  }

  @override
  Future<WifiConnectStatus> reconnectWifi() async {
    final route = await DeviceWifi.prepareCameraRoute();
    if (route.clientIp == null) {
      throw StateError(
        'Not on camera Wi‑Fi — connect manually in system Settings first',
      );
    }
    final ssid = route.ssid ?? await _loadRememberedCameraSsid();
    if (ssid != null && ssid.isNotEmpty) {
      await _rememberCameraSsid(ssid);
    }
    return getWifiStatus();
  }

  /// Wait until the phone has a 192.168.42.x address (manual system Wi‑Fi join).
  Future<String?> _ensureOnCameraWifi({
    void Function(String message)? onProgress,
    String? ssidOverride,
    String? password,
    int wifiPollAttempts = 30,
  }) async {
    await DeviceWifi.releaseCameraNetwork();

    if (ssidOverride != null && ssidOverride.trim().isNotEmpty) {
      await _rememberCameraSsid(ssidOverride.trim());
    }

    onProgress?.call('Checking camera Wi‑Fi…');
    for (var i = 0; i < wifiPollAttempts; i++) {
      final route = await DeviceWifi.prepareCameraRoute();
      if (route.clientIp != null) {
        // ignore: avoid_print
        print(
          'Protocol Connect: on camera Wi‑Fi ip=${route.clientIp} '
          'ssid=${route.ssid} bound=${route.bound} attempt=${i + 1}',
        );
        onProgress?.call(
          'Connecting…',
        );
        return route.clientIp;
      }
      if (i == 0 ||
          i == 5 ||
          i == wifiPollAttempts - 1 ||
          (wifiPollAttempts <= 5 && i == wifiPollAttempts - 1)) {
        await DeviceWifi.logNetworkSnapshot(
          'ensureOnCameraWifi:poll ${i + 1}/$wifiPollAttempts',
        );
      }
      if (i == 0 && wifiPollAttempts > 3) {
        onProgress?.call(
          'Connect to the camera Wi‑Fi in system Settings first '
          '(192.168.42.x required)…',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    throw StateError(
      'Not on camera Wi‑Fi (need 192.168.42.x). '
      'Turn off mobile data → Settings → Wi‑Fi → connect to the camera SSID '
      '(open network) → return here and tap Connect.',
    );
  }

  Future<String?> _prepareCameraTcpRoute({
    void Function(String message)? onProgress,
    String? clientIpHint,
  }) async {
    onProgress?.call('Binding camera network…');
    await DeviceWifi.logNetworkSnapshot('prepareTcpRoute:start ipHint=$clientIpHint');
    await Future<void>.delayed(const Duration(milliseconds: 500));

    String? clientIp = clientIpHint;
    for (var i = 0; i < 10; i++) {
      final bound = await DeviceWifi.bindToCameraNetwork();
      clientIp ??= await DeviceWifi.clientIpOnCameraSubnet();
      if (clientIp != null) {
        final reachable = await DeviceWifi.probeCameraTcp();
        // ignore: avoid_print
        print(
          'Protocol Connect: route ready clientIp=$clientIp bound=$bound '
          'probe=$reachable attempt=${i + 1}',
        );
        await DeviceWifi.logNetworkSnapshot(
          'prepareTcpRoute:ok ip=$clientIp probe=$reachable',
        );
        return clientIp;
      }
      if (i == 0 || i == 4 || i == 9) {
        await DeviceWifi.logNetworkSnapshot('prepareTcpRoute:poll ${i + 1}/10');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }

    await DeviceWifi.logNetworkSnapshot('prepareTcpRoute:failed');
    throw StateError(
      'Lost camera Wi‑Fi address. Stay on the camera SSID in system Settings, '
      'turn off mobile data, then tap Connect again.',
    );
  }

  Future<void> _assertReachableCameraSubnet() async {
    if (await DeviceWifi.isOnCameraSubnet()) return;
    throw StateError(
      'Not on camera Wi‑Fi (192.168.42.x). '
      'Turn off mobile data, confirm SSID, then retry',
    );
  }

  @override
  Future<bool> connect({
    void Function(String message)? onProgress,
    String? cameraWifiSsid,
    String? cameraWifiPassword,
    int wifiPollAttempts = 30,
  }) async {
    if (_connectInFlight) {
      onProgress?.call('Connect already in progress…');
      final end = DateTime.now().add(const Duration(seconds: 180));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (_tcp.isConnected && _tcp.sessionToken != null) return true;
      }
      throw StateError('Connect already in progress — timed out waiting');
    }

    _connectInFlight = true;
    try {
      for (var i = 0; i < 40 && _handlingSessionLost; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      if (_tcp.isConnected && _tcp.sessionToken != null) {
        if (!_heartBeat.isRunning) _heartBeat.start();
        _camera = _camera.copyWith(
          connectionStatus: CameraConnectionStatus.connected,
          ip: CameraConfig.commandIp,
        );
        return true;
      }

      onProgress?.call('Connecting…');
      _heartBeat.stop();
      await _tcp.disconnect(sendStopSession: false);
      // ignore: avoid_print
      print(
        'Protocol Connect: begin ssidOverride=$cameraWifiSsid '
        'manualWifiOnly=true',
      );
      await DeviceWifi.logNetworkSnapshot('connect:begin');

      final clientIpFromWifi = await _ensureOnCameraWifi(
        onProgress: onProgress,
        ssidOverride: cameraWifiSsid,
        password: cameraWifiPassword,
        wifiPollAttempts: wifiPollAttempts,
      );
      final clientIp = await _prepareCameraTcpRoute(
        onProgress: onProgress,
        clientIpHint: clientIpFromWifi,
      );
      await _assertReachableCameraSubnet();

      final host = CameraConfig.commandIp;
      final port = CameraConfig.commandPort;

      int? token;
      Object? lastError;
      const maxAttempts = 4;
      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          onProgress?.call('Connecting…');
          await DeviceWifi.bindToCameraNetwork();
          // ignore: avoid_print
          print(
            'Protocol Connect: TCP+START_SESSION $host:$port '
            '(attempt $attempt/$maxAttempts clientIp=$clientIp)',
          );
          await _tcp.connect(
            host,
            port,
            sourceIpHint: clientIp,
          );
          token = await _tcp.startSession();
          lastError = null;
          break;
        } catch (error) {
          lastError = error;
          // ignore: avoid_print
          print(
            'Protocol Connect attempt $attempt/$maxAttempts failed: $error',
          );
          await _tcp.disconnect(sendStopSession: false);
          if (attempt < maxAttempts) {
            final backoffMs = 800 * attempt;
            await Future<void>.delayed(Duration(milliseconds: backoffMs));
          }
        }
      }

      if (token == null) {
        _camera = _camera.copyWith(
          connectionStatus: CameraConnectionStatus.error,
        );
        final msg = lastError?.toString() ?? 'Connect failed';
        if (msg.toLowerCase().contains('socket') ||
            msg.toLowerCase().contains('connection failed') ||
            msg.toLowerCase().contains('connection refused') ||
            msg.toLowerCase().contains('timed out')) {
          throw StateError(
            'Cannot reach camera at ${CameraConfig.commandIp}:${CameraConfig.commandPort}. '
            'Check camera is on, SSID correct, and try turning off mobile data',
          );
        }
        throw lastError ?? StateError('Connect failed');
      }

      _tcp.setOperatingState('prerecording');
      _playback.clearCache();
      _heartBeat.start();

      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.connected,
        ip: host,
      );
      return true;
    } catch (error) {
      await DeviceWifi.logNetworkSnapshot('connect:failed $error');
      _heartBeat.stop();
      await _tcp.disconnect(sendStopSession: false);
      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.error,
      );
      throw error is StateError ? error : StateError('$error');
    } finally {
      _connectInFlight = false;
    }
  }

  Future<void> _onSessionLost(Object error) async {
    if (_handlingSessionLost) return;
    _handlingSessionLost = true;
    _heartBeat.stop();
    try {
      // ignore: avoid_print
      print('Protocol session lost: $error');
      _tcp.injectNotification({
        'msg_id': 7,
        'type': 'connection_lost',
        'param': '$error',
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      try {
        await _playback.exit();
      } catch (_) {}
      await _tcp.disconnect(sendStopSession: false);
      _tcp.setOperatingState(null);
      _playback.clearCache();
      await _downloads.clearAll();
      noteSessionLost();
    } finally {
      _handlingSessionLost = false;
    }
  }

  @override
  void noteSessionLost() {
    PlaybackMemoryCache.clear();
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.disconnected,
    );
  }

  @override
  Future<void> disconnect() async {
    _heartBeat.stop();
    try {
      try {
        await _playback.exit();
      } catch (_) {}
      await _tcp.disconnect(sendStopSession: true);
    } finally {
      _tcp.setOperatingState(null);
      _playback.clearCache();
      await _downloads.clearAll();
      await DeviceWifi.releaseCameraNetwork();
      noteSessionLost();
    }
  }

  @override
  Future<CameraModel> getStatus() async {
    final connected = _tcp.isConnected && _tcp.sessionToken != null;
    _camera = _camera.copyWith(
      connectionStatus: connected
          ? CameraConnectionStatus.connected
          : CameraConnectionStatus.disconnected,
      ip: CameraConfig.commandIp,
    );
    return _camera;
  }

  void _requireSession() {
    if (!_tcp.isConnected || _tcp.sessionToken == null) {
      throw StateError('Not connected — tap Connect first');
    }
  }

  @override
  Future<CameraStatus?> getCameraStatus() async {
    // ignore: avoid_print
    print('getCameraStatus → TCP msg_id 11');
    try {
      _requireSession();
      final raw = await _tcp.queryDeviceStatus();
      final status = CameraStatus.fromJson({
        'brand': raw['brand'],
        'model': raw['model'],
        'fw_ver': raw['fw_ver'],
        'battery_level': raw['battery_level'],
        'total_storage': raw['total_storage'],
        'free_storage': raw['free_storage'],
        'usb_connect': raw['usb_connect'],
        'charging_status': raw['charging_status'],
        'camera_state': raw['camera_state'] ?? raw['cameraState'],
      });
      _camera = _camera.copyWith(
        name: status.displayName.isEmpty ? _camera.name : status.displayName,
        battery: status.batteryLevel,
        storage: status.storageLabel,
        connectionStatus: CameraConnectionStatus.connected,
      );
      return status;
    } catch (error) {
      // ignore: avoid_print
      print('getCameraStatus error: $error');
      return null;
    }
  }

  @override
  Future<String?> enterPlayback() async {
    _requireSession();
    await _playback.enter();
    return _tcp.operatingState ?? 'idle';
  }

  @override
  Future<String?> exitPlayback() async {
    _requireSession();
    await _playback.exit();
    return _tcp.operatingState ?? 'prerecording';
  }

  @override
  Future<String?> ensurePrerecording() async {
    _requireSession();
    await _playback.ensurePrerecording();
    return _tcp.operatingState ?? 'prerecording';
  }

  @override
  Future<String?> getOperatingState() async {
    final state = _tcp.operatingState;
    if (state == null) return null;
    final text = state.trim();
    return text.isEmpty ? null : text;
  }

  @override
  Future<List<VideoFolder>> getPlaybackIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    _requireSession();
    // ignore: avoid_print
    print(
      'Protocol getPlaybackIndex offset=$offset limit=$limit '
      'vw=$viewportWidth vh=$viewportHeight',
    );
    final folders = await _playback.fetchIndex(
      offset: offset,
      limit: (limit != null && limit > 0) ? limit : null,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
    );
    lastPlaybackIndexComplete = _playback.lastListingComplete;
    return _parseFolders(folders);
  }

  @override
  Future<List<VideoFolder>> getVideos({
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    _requireSession();
    final folders = await _playback.fetchCatalog(
      fetchThumbnails: false,
      limit: (limit != null && limit > 0) ? limit : null,
      viewportWidth: viewportWidth,
      viewportHeight: viewportHeight,
    );
    return _parseFolders(folders);
  }

  @override
  Future<String?> getVideoThumbnail(String remotePath) async {
    if (remotePath.isEmpty) return null;
    try {
      _requireSession();
      final jpeg = await _playback.fetchThumb(remotePath);
      if (jpeg == null || jpeg.isEmpty) return null;
      return base64Encode(jpeg);
    } catch (error) {
      // ignore: avoid_print
      print('getVideoThumbnail failed: $error');
      return null;
    }
  }

  @override
  Future<VideoCellMedia?> getVideoCellMedia(String remotePath) async {
    if (remotePath.isEmpty) return null;
    try {
      _requireSession();
      final body = await _playback.fetchThumbWithMeta(remotePath);
      if (body == null) return null;
      final b64 = body['thumbnail_base64']?.toString();
      if (b64 == null || b64.isEmpty) return null;
      final durationSec = body['duration_sec'];
      final sec = durationSec is int
          ? durationSec
          : int.tryParse('$durationSec') ?? 0;
      final sizeRaw = body['size'];
      final size = sizeRaw is int ? sizeRaw : int.tryParse('$sizeRaw');
      return VideoCellMedia(
        thumbnailBase64: b64,
        durationSec: sec,
        resolution: '${body['resolution'] ?? '—'}',
        size: size,
        date: body['date']?.toString(),
      );
    } catch (error) {
      // ignore: avoid_print
      print('getVideoCellMedia failed: $error');
      return null;
    }
  }

  VideoDownloadStatus _statusFromJob(PlaybackDownloadJob job) {
    final playUrl = (job.done && !job.failed && job.localPath.isNotEmpty)
        ? Uri.file(job.localPath).toString()
        : null;
    return VideoDownloadStatus.fromJson(job.toJson(), playUrl: playUrl);
  }

  @override
  Future<VideoDownloadStatus> startVideoDownload(String remotePath) async {
    if (remotePath.isEmpty) {
      throw StateError('Missing remote path');
    }
    _requireSession();
    final job = await _downloads.start(remotePath);
    return _statusFromJob(job);
  }

  @override
  Future<VideoDownloadStatus> getVideoDownloadStatus(String jobId) async {
    if (jobId.isEmpty) {
      throw StateError('Missing job_id');
    }
    final job = _downloads.job(jobId);
    if (job == null) {
      throw StateError('Unknown job_id');
    }
    return _statusFromJob(job);
  }

  @override
  Future<void> deleteVideo(String remotePath) async {
    if (remotePath.isEmpty) {
      throw StateError('Missing remote path');
    }
    _requireSession();
    await _playback.deleteVideo(remotePath);
    await _downloads.purgeLocal(remotePath);
  }

  @override
  Future<void> deleteFolder(String folderPath) async {
    if (folderPath.isEmpty) {
      throw StateError('Missing folder path');
    }
    _requireSession();
    await _playback.deleteFolder(folderPath);
  }

  List<VideoFolder> _parseFolders(Object? raw) {
    if (raw is! List) return const [];
    final folders = <VideoFolder>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final date = '${item['date'] ?? ''}'.trim();
      final videosRaw = item['videos'];
      if (videosRaw is! List) continue;
      final videos = <VideoFile>[];
      for (final v in videosRaw) {
        if (v is! Map) continue;
        final durationSec = v['duration_sec'];
        final sec = durationSec is int
            ? durationSec
            : int.tryParse('$durationSec') ?? 0;
        final sizeRaw = v['size'];
        final size = sizeRaw is int ? sizeRaw : int.tryParse('$sizeRaw') ?? 0;
        final thumb = v['thumbnail_base64']?.toString();
        videos.add(
          VideoFile(
            id: '${v['id'] ?? v['remote_path'] ?? ''}',
            name: '${v['name'] ?? 'VIDEO'}',
            duration: Duration(seconds: sec),
            resolution: '${v['resolution'] ?? '—'}',
            frameRate: '${v['frame_rate'] ?? ''}',
            size: size,
            remotePath: '${v['remote_path'] ?? ''}',
            downloaded: v['downloaded'] == true,
            date: '${v['date'] ?? date}',
            thumbnailBase64: (thumb == null || thumb.isEmpty) ? null : thumb,
          ),
        );
      }
      if (date.isNotEmpty) {
        folders.add(VideoFolder(date: date, videos: videos));
      }
    }
    return folders;
  }

  @override
  Future<void> enterSettings() async {
    _requireSession();
    await _tcp.sendSettingsMenu('Menu_Enter');
    await _tcp.waitForStateChange(
      'idle',
      timeout: const Duration(seconds: 10),
    );
  }

  @override
  Future<void> exitSettings() async {
    _requireSession();
    await _tcp.ensureIdleBeforeExit();
    await _tcp.sendSettingsMenu('Menu_Exit');
    await _tcp.waitForStateChange(
      'prerecording',
      timeout: const Duration(seconds: 10),
    );
  }

  @override
  Future<List<SettingModel>> getSettings() async {
    _requireSession();
    final raw = await _tcp.getCameraSettings();
    final param = raw['param'];
    if (param is! List) return const [];
    final out = <SettingModel>[];
    for (final item in param) {
      if (item is! Map || item.isEmpty) continue;
      final entry = item.entries.first;
      final key = '${entry.key}'.trim();
      if (key.isEmpty) continue;
      final value = '${entry.value}'.trimRight();
      out.add(
        SettingModel(
          key: key,
          name: key,
          value: value,
          type: key == 'Device Name' ? SettingType.text : SettingType.choice,
        ),
      );
    }
    return out;
  }

  @override
  Future<List<String>> getSettingOptions(String key) async {
    _requireSession();
    final raw = await _tcp.getSettingOptions(key);
    final optionsRaw = raw['options'];
    if (optionsRaw is! List) return const [];
    final options = <String>[];
    for (final item in optionsRaw) {
      final label = _settingOptionLabel('$item');
      if (label.isNotEmpty) options.add(label);
    }
    return options;
  }

  String _settingOptionLabel(String raw) {
    final text = raw.trim();
    final sep = text.indexOf(':/');
    if (sep > 0) return text.substring(0, sep).trim();
    return text;
  }

  @override
  Future<void> setSetting(String key, dynamic value) async {
    _requireSession();
    await _tcp.setCameraSetting(key, '$value');
  }

  @override
  Future<void> startRecord() async {
    _requireSession();
    await _tcp.startRecord();
  }

  @override
  Future<String?> stopRecord() async {
    _requireSession();
    final raw = await _tcp.stopRecord();
    _playback.invalidateListing();
    final response = raw['response'];
    final event = raw['event'];
    final param = event is Map
        ? event['param']
        : (response is Map ? response['param'] : null);
    if (param == null) return null;
    final text = '$param';
    return text.isEmpty ? null : text;
  }

  @override
  Future<void> adjustStep(AdjustDirection direction) =>
      _adjust(direction.stepParam);

  @override
  Future<void> adjustContinuousStart(AdjustDirection direction) =>
      _adjust(direction.continuousParam);

  @override
  Future<void> adjustContinuousStop() => _adjust('Adjust_Continuous:Stop');

  @override
  Future<void> enterWindowAdjust() => _adjust('Adjust:Enter');

  @override
  Future<void> exitWindowAdjust() => _adjust('Adjust:Exit');

  Future<void> _adjust(String param) async {
    _requireSession();
    // ignore: avoid_print
    print('Protocol adjust param=$param');
    await _tcp.sendWindowAdjust(param);
  }

  @override
  Future<void> zoomIn() async {}

  @override
  Future<void> zoomOut() async {}

  File get _ssidCacheFile => File(
        '${Directory.systemTemp.path}/wifi_camera_last_ssid.txt',
      );

  Future<void> _rememberCameraSsid(String ssid) async {
    _cachedCameraSsid = ssid;
    try {
      await _ssidCacheFile.writeAsString(ssid);
    } catch (_) {}
  }

  Future<String?> _loadRememberedCameraSsid() async {
    if (_cachedCameraSsid != null && _cachedCameraSsid!.isNotEmpty) {
      return _cachedCameraSsid;
    }
    try {
      final file = _ssidCacheFile;
      if (await file.exists()) {
        final text = (await file.readAsString()).trim();
        if (text.isNotEmpty) {
          _cachedCameraSsid = text;
          return text;
        }
      }
    } catch (_) {}
    return null;
  }
}

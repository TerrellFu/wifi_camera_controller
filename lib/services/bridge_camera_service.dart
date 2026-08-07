import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/camera_config.dart';
import '../data/playback_memory_cache.dart';
import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';
import 'camera_service.dart';

/// Real Session + Status via Windows Camera Bridge (HTTP → TCP JSON).
class BridgeCameraService implements CameraService {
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

  int? _sessionToken;

  Uri get _connectUri => Uri.parse('${CameraConfig.bridgeBaseUrl}/connect');
  Uri get _disconnectUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/disconnect');
  Uri get _sessionUri => Uri.parse('${CameraConfig.bridgeBaseUrl}/session');
  Uri get _statusUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}${CameraConfig.deviceStatusPath}');
  Uri get _recordStartUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/record/start');
  Uri get _recordStopUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/record/stop');
  Uri get _adjustUri => Uri.parse('${CameraConfig.bridgeBaseUrl}/adjust');
  Uri get _playbackEnterUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/enter');
  Uri get _playbackExitUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/exit');
  Uri get _playbackVideosUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/videos');
  Uri get _playbackIndexUri =>
      Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/index');

  @override
  Future<bool> connect() async {
    late final http.Response response;
    try {
      response = await http
          .post(_connectUri)
          .timeout(const Duration(seconds: 12));
    } on Exception catch (error) {
      _sessionToken = null;
      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.error,
      );
      throw StateError(
        'Camera Bridge unreachable at ${CameraConfig.bridgeBaseUrl}. '
        'Start tools/camera_bridge/start_bridge.bat. ($error)',
      );
    }

    final body = _decodeMap(response.body);
    final connected = body['connected'] == true;
    if (!connected) {
      final reason = body['error']?.toString() ?? 'Connect failed';
      _sessionToken = null;
      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.error,
      );
      throw StateError(reason);
    }

    final token = body['token'];
    _sessionToken = token is int ? token : int.tryParse('$token');
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.connected,
      ip: CameraConfig.commandIp,
    );
    return true;
  }

  @override
  Future<void> disconnect() async {
    try {
      await http
          .post(_disconnectUri)
          .timeout(const Duration(seconds: 12));
    } finally {
      _sessionToken = null;
      PlaybackMemoryCache.clear();
      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.disconnected,
      );
    }
  }

  @override
  Future<CameraModel> getStatus() async {
    try {
      final response = await http
          .get(_sessionUri)
          .timeout(const Duration(seconds: 4));
      final body = _decodeMap(response.body);
      final connected = body['connected'] == true;
      final token = body['token'];
      _sessionToken = connected
          ? (token is int ? token : int.tryParse('$token'))
          : null;
      _camera = _camera.copyWith(
        connectionStatus: connected
            ? CameraConnectionStatus.connected
            : CameraConnectionStatus.disconnected,
        ip: CameraConfig.commandIp,
      );
    } catch (_) {
      _sessionToken = null;
      _camera = _camera.copyWith(
        connectionStatus: CameraConnectionStatus.disconnected,
        ip: CameraConfig.commandIp,
      );
    }
    return _camera;
  }

  @override
  Future<CameraStatus?> getCameraStatus() async {
    // ignore: avoid_print
    print('getCameraStatus → GET ${CameraConfig.deviceStatusPath}');
    try {
      final response = await http
          .get(_statusUri)
          .timeout(const Duration(seconds: 8));
      final body = _decodeMap(response.body);
      if (body['success'] != true) {
        final reason = body['error']?.toString() ?? 'status failed';
        // ignore: avoid_print
        print('getCameraStatus: $reason');
        return null;
      }
      final data = body['data'];
      if (data is! Map) return null;
      final map = Map<String, dynamic>.from(data);
      final status = CameraStatus.fromJson(map);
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
  Future<void> enterPlayback() async {
    // ignore: avoid_print
    print('POST /playback/enter');
    late final http.Response response;
    try {
      response = await http
          .post(_playbackEnterUri)
          .timeout(const Duration(seconds: 15));
    } on Exception catch (error) {
      throw StateError('Playback enter failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(
        body['error']?.toString() ?? 'Playback enter failed',
      );
    }
  }

  @override
  Future<void> exitPlayback() async {
    // ignore: avoid_print
    print('POST /playback/exit');
    try {
      final response = await http
          .post(_playbackExitUri)
          .timeout(const Duration(seconds: 12));
      final body = _decodeMap(response.body);
      if (body['success'] != true) {
        // ignore: avoid_print
        print('Playback exit error: ${body['error']}');
      }
    } on Exception catch (error) {
      // ignore: avoid_print
      print('Playback exit failed: $error');
    }
  }

  @override
  Future<List<VideoFolder>> getPlaybackIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    // ignore: avoid_print
    print(
      'GET /playback/index offset=$offset limit=$limit '
      'vw=$viewportWidth vh=$viewportHeight',
    );
    final params = <String, String>{};
    if (offset != null && offset >= 0) params['offset'] = '$offset';
    if (limit != null && limit > 0) params['limit'] = '$limit';
    if (viewportWidth != null && viewportWidth > 0) {
      params['vw'] = viewportWidth.toStringAsFixed(1);
    }
    if (viewportHeight != null && viewportHeight > 0) {
      params['vh'] = viewportHeight.toStringAsFixed(1);
    }
    final uri = params.isEmpty
        ? _playbackIndexUri
        : _playbackIndexUri.replace(queryParameters: params);
    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 120));
    } on Exception catch (error) {
      throw StateError('Playback index failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(
        body['error']?.toString() ?? 'Playback index failed',
      );
    }
    return _parseFolders(body['folders']);
  }

  @override
  Future<List<VideoFolder>> getVideos({
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    // ignore: avoid_print
    print(
      'GET /playback/videos limit=$limit vw=$viewportWidth vh=$viewportHeight',
    );
    final params = <String, String>{};
    if (limit != null && limit > 0) params['limit'] = '$limit';
    if (viewportWidth != null && viewportWidth > 0) {
      params['vw'] = viewportWidth.toStringAsFixed(1);
    }
    if (viewportHeight != null && viewportHeight > 0) {
      params['vh'] = viewportHeight.toStringAsFixed(1);
    }
    final uri = params.isEmpty
        ? _playbackVideosUri
        : _playbackVideosUri.replace(queryParameters: params);
    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 180));
    } on Exception catch (error) {
      throw StateError('Playback videos failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(
        body['error']?.toString() ?? 'Playback videos failed',
      );
    }
    return _parseFolders(body['folders']);
  }

  @override
  Future<String?> getVideoThumbnail(String remotePath) async {
    if (remotePath.isEmpty) return null;
    final uri = Uri.parse(
      '${CameraConfig.bridgeBaseUrl}/playback/thumb',
    ).replace(queryParameters: {'path': remotePath});
    // ignore: avoid_print
    print('GET /playback/thumb path=$remotePath');
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 12));
      final body = _decodeMap(response.body);
      if (body['success'] != true) return null;
      final b64 = body['thumbnail_base64']?.toString();
      if (b64 == null || b64.isEmpty) return null;
      return b64;
    } on Exception catch (error) {
      // ignore: avoid_print
      print('getVideoThumbnail failed: $error');
      return null;
    }
  }

  @override
  Future<VideoCellMedia?> getVideoCellMedia(String remotePath) async {
    if (remotePath.isEmpty) return null;
    final uri = Uri.parse(
      '${CameraConfig.bridgeBaseUrl}/playback/thumb',
    ).replace(queryParameters: {
      'path': remotePath,
      'meta': '1',
    });
    // ignore: avoid_print
    print('GET /playback/thumb meta=1 path=$remotePath');
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      final body = _decodeMap(response.body);
      if (body['success'] != true) return null;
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
    } on Exception catch (error) {
      // ignore: avoid_print
      print('getVideoCellMedia failed: $error');
      return null;
    }
  }

  String _mediaUrl(String jobId) =>
      '${CameraConfig.bridgeBaseUrl}/playback/media'
      '?job_id=${Uri.encodeQueryComponent(jobId)}';

  VideoDownloadStatus _statusFromBody(Map<String, dynamic> body) {
    final jobId = '${body['job_id'] ?? ''}';
    final done = body['done'] == true;
    final failed = body['failed'] == true;
    return VideoDownloadStatus.fromJson(
      body,
      playUrl: (done && !failed && jobId.isNotEmpty) ? _mediaUrl(jobId) : null,
    );
  }

  @override
  Future<VideoDownloadStatus> startVideoDownload(String remotePath) async {
    if (remotePath.isEmpty) {
      throw StateError('Missing remote path');
    }
    final uri = Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/download');
    // ignore: avoid_print
    print('POST /playback/download path=$remotePath');
    late final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'path': remotePath}),
          )
          .timeout(const Duration(seconds: 30));
    } on Exception catch (error) {
      throw StateError('Download start failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(body['error']?.toString() ?? 'Download start failed');
    }
    return _statusFromBody(body);
  }

  @override
  Future<VideoDownloadStatus> getVideoDownloadStatus(String jobId) async {
    if (jobId.isEmpty) {
      throw StateError('Missing job_id');
    }
    final uri = Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/download')
        .replace(queryParameters: {'job_id': jobId});
    late final http.Response response;
    try {
      response = await http.get(uri).timeout(const Duration(seconds: 8));
    } on Exception catch (error) {
      throw StateError('Download status failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(body['error']?.toString() ?? 'Download status failed');
    }
    return _statusFromBody(body);
  }

  @override
  Future<void> deleteVideo(String remotePath) async {
    if (remotePath.isEmpty) {
      throw StateError('Missing remote path');
    }
    final uri = Uri.parse('${CameraConfig.bridgeBaseUrl}/playback/delete');
    // ignore: avoid_print
    print('POST /playback/delete path=$remotePath');
    late final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'path': remotePath}),
          )
          .timeout(const Duration(seconds: 30));
    } on Exception catch (error) {
      throw StateError('Delete failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(body['error']?.toString() ?? 'Delete failed');
    }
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
  Future<List<SettingModel>> getSettings() async => const [];

  @override
  Future<void> setSetting(String key, dynamic value) async {}

  @override
  Future<void> startRecord() async {
    late final http.Response response;
    try {
      response = await http
          .post(_recordStartUri)
          .timeout(const Duration(seconds: 12));
    } on Exception catch (error) {
      throw StateError('Record start failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(body['error']?.toString() ?? 'Record start failed');
    }
  }

  @override
  Future<String?> stopRecord() async {
    late final http.Response response;
    try {
      response = await http
          .post(_recordStopUri)
          .timeout(const Duration(seconds: 12));
    } on Exception catch (error) {
      throw StateError('Record stop failed: $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      throw StateError(body['error']?.toString() ?? 'Record stop failed');
    }
    final param = body['param'];
    if (param == null) return null;
    final text = '$param';
    return text.isEmpty ? null : text;
  }

  @override
  Future<void> adjustStep(AdjustDirection direction) =>
      _postAdjust(direction.stepParam);

  @override
  Future<void> adjustContinuousStart(AdjustDirection direction) =>
      _postAdjust(direction.continuousParam);

  @override
  Future<void> adjustContinuousStop() =>
      _postAdjust('Adjust_Continuous:Stop');

  @override
  Future<void> exitWindowAdjust() => _postAdjust('Exit_Adjust:');

  Future<void> _postAdjust(String param) async {
    // ignore: avoid_print
    print('POST /adjust param=$param');
    late final http.Response response;
    try {
      response = await http
          .post(
            _adjustUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'param': param}),
          )
          .timeout(const Duration(seconds: 8));
    } on Exception catch (error) {
      // ignore: avoid_print
      print('POST /adjust failed: $error');
      throw StateError('Window adjust failed ($param): $error');
    }
    final body = _decodeMap(response.body);
    if (body['success'] != true) {
      final reason =
          body['error']?.toString() ?? 'Window adjust failed ($param)';
      // ignore: avoid_print
      print('POST /adjust error: $reason');
      throw StateError(reason);
    }
  }

  @override
  Future<void> zoomIn() async {}

  @override
  Future<void> zoomOut() async {}

  int? get sessionToken => _sessionToken;

  Map<String, dynamic> _decodeMap(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }
    throw const FormatException('Expected JSON object from Camera Bridge');
  }
}

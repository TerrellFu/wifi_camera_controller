import 'dart:async';
import 'dart:io';

import 'camera_tcp_client.dart';

/// In-flight / completed Playback file download (msg_id 1285 → :8787).
class PlaybackDownloadJob {
  PlaybackDownloadJob({
    required this.id,
    required this.remotePath,
    required this.localPath,
    required this.startedAt,
  });

  final String id;
  final String remotePath;
  final String localPath;
  final DateTime startedAt;

  int totalBytes = 0;
  int receivedBytes = 0;
  var done = false;
  var failed = false;
  String? error;
  String? md5;

  int get elapsedMs =>
      DateTime.now().difference(startedAt).inMilliseconds;

  Map<String, dynamic> toJson() => {
        'job_id': id,
        'path': remotePath,
        'local_path': localPath,
        'total': totalBytes,
        'received': receivedBytes,
        'elapsed_ms': elapsedMs,
        'done': done,
        'failed': failed,
        'error': error,
        'md5': md5,
        'progress': totalBytes <= 0
            ? 0.0
            : (receivedBytes / totalBytes).clamp(0.0, 1.0),
      };
}

/// Downloads camera MP4s to a local cache directory via TCP 1285 + :8787.
class PlaybackDownloadService {
  PlaybackDownloadService(this._tcp);

  final CameraTcpClient _tcp;
  final Map<String, PlaybackDownloadJob> _jobs = {};
  final Map<String, String> _pathToJobId = {};
  final Map<String, IOSink> _openSinks = {};

  /// Bumped on [clearAll] so in-flight downloads abort and drop their files.
  var _clearGen = 0;

  static Directory cacheDirectory() {
    return Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}wifi_camera_playback',
    );
  }

  Directory get _cacheDir {
    final dir = cacheDirectory();
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  PlaybackDownloadJob? job(String id) => _jobs[id];

  /// Start (or reuse) a download for [remotePath]. Returns job snapshot.
  Future<PlaybackDownloadJob> start(String remotePath) async {
    final existingId = _pathToJobId[remotePath];
    if (existingId != null) {
      final existing = _jobs[existingId];
      if (existing != null && !existing.failed) {
        if (existing.done && File(existing.localPath).existsSync()) {
          return existing;
        }
        if (!existing.done) {
          return existing;
        }
      }
    }

    final id = '${DateTime.now().millisecondsSinceEpoch}_${_jobs.length}';
    final fileName =
        remotePath.split('/').last.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final localPath =
        '${_cacheDir.path}${Platform.pathSeparator}${id}_$fileName';
    final job = PlaybackDownloadJob(
      id: id,
      remotePath: remotePath,
      localPath: localPath,
      startedAt: DateTime.now(),
    );
    _jobs[id] = job;
    _pathToJobId[remotePath] = id;

    // Run in background so HTTP can return immediately for polling.
    unawaited(_run(job));
    return job;
  }

  Future<void> _run(PlaybackDownloadJob job) async {
    final gen = _clearGen;
    IOSink? sink;
    try {
      if (gen != _clearGen) return;
      final file = File(job.localPath);
      var offset = 0;
      const maxAttempts = 5;
      Object? lastError;

      for (var attempt = 1; attempt <= maxAttempts; attempt++) {
        if (gen != _clearGen) return;
        try {
          final mode = offset > 0 ? FileMode.append : FileMode.write;
          if (offset <= 0 && file.existsSync()) {
            try {
              file.deleteSync();
            } catch (_) {}
          }
          sink = file.openWrite(mode: mode);
          _openSinks[job.id] = sink;
          print(
            'Download job ${job.id} attempt $attempt/$maxAttempts '
            'offset=$offset path=${job.remotePath}',
          );
          final result = await _tcp.sendGetFile(
            job.remotePath,
            sink: sink,
            byteOffset: offset,
            onProgress: (received, total) {
              job.receivedBytes = received;
              job.totalBytes = total;
            },
          );

          if (gen != _clearGen) {
            await _closeSink(job.id, sink);
            sink = null;
            _deleteFileQuiet(job.localPath);
            return;
          }

          await sink.flush();
          await _closeSink(job.id, sink);
          sink = null;

          job.receivedBytes = result.received;
          if (job.totalBytes <= 0) {
            job.totalBytes = result.size > 0 ? result.size : result.received;
          }

          final notif = result.completeNotif;
          if (notif != null) {
            final param = notif['param'];
            if (param is List) {
              for (final item in param) {
                if (item is Map && item.containsKey('md5sum')) {
                  job.md5 = '${item['md5sum']}';
                }
              }
            }
          }

          if (gen != _clearGen) {
            _deleteFileQuiet(job.localPath);
            return;
          }

          job.done = true;
          print(
            'Download job ${job.id} done '
            '${job.receivedBytes}/${job.totalBytes} '
            'in ${job.elapsedMs}ms → ${job.localPath}',
          );
          return;
        } catch (error) {
          lastError = error;
          await _closeSink(job.id, sink);
          sink = null;
          final msg = error.toString();
          final incomplete = msg.contains('GetFile incomplete');
          print(
            'Download job ${job.id} attempt $attempt failed: $error',
          );
          if (!incomplete || attempt >= maxAttempts) {
            break;
          }
          // Resume from bytes already on disk when possible.
          var have = 0;
          try {
            if (file.existsSync()) have = file.lengthSync();
          } catch (_) {}
          if (have > offset &&
              (job.totalBytes <= 0 || have < job.totalBytes)) {
            offset = have;
            job.receivedBytes = have;
            print(
              'Download job ${job.id} will resume at offset=$offset '
              '(have $have / ${job.totalBytes})',
            );
          } else {
            offset = 0;
            _deleteFileQuiet(job.localPath);
            print('Download job ${job.id} full retry from offset=0');
          }
          await Future<void>.delayed(
            Duration(milliseconds: 400 * attempt),
          );
        }
      }

      job.failed = true;
      job.error = lastError?.toString() ?? 'Download failed';
      if (gen == _clearGen) {
        _deleteFileQuiet(job.localPath);
      }
      print('Download job ${job.id} FAILED after retries: ${job.error}');
    } catch (error, stack) {
      print('Download job ${job.id} failed: $error\n$stack');
      job.failed = true;
      job.error = error.toString();
      await _closeSink(job.id, sink);
      sink = null;
      if (gen == _clearGen) {
        _deleteFileQuiet(job.localPath);
      }
    } finally {
      await _closeSink(job.id, sink);
      if (gen != _clearGen) {
        _deleteFileQuiet(job.localPath);
      }
    }
  }

  Future<void> _closeSink(String jobId, IOSink? sink) async {
    _openSinks.remove(jobId);
    if (sink == null) return;
    try {
      await sink.flush();
    } catch (_) {}
    try {
      await sink.close();
    } catch (_) {}
  }

  static void _deleteFileQuiet(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Remove local download cache for [remotePath] (file + job bookkeeping).
  Future<void> purgeLocal(String remotePath) async {
    if (remotePath.isEmpty) return;
    final id = _pathToJobId.remove(remotePath);
    if (id == null) return;
    final job = _jobs.remove(id);
    if (job == null) return;
    final sink = _openSinks[id];
    await _closeSink(id, sink);
    final ok = await _deleteWithRetry(job.localPath);
    if (ok) {
      print('Purged local download ${job.localPath}');
    } else {
      print('Purge local download FAILED (still locked?): ${job.localPath}');
    }
  }

  /// Drop all download jobs and wipe the local playback cache directory
  /// (same lifecycle as thumb cache — cleared on disconnect).
  Future<void> clearAll() async {
    _clearGen++;
    final sinks = List<MapEntry<String, IOSink>>.from(_openSinks.entries);
    _openSinks.clear();
    for (final entry in sinks) {
      try {
        await entry.value.flush();
      } catch (_) {}
      try {
        await entry.value.close();
      } catch (_) {}
    }

    final knownPaths = [for (final job in _jobs.values) job.localPath];
    _jobs.clear();
    _pathToJobId.clear();

    final remaining = await wipeCacheDirectory(extraPaths: knownPaths);
    if (remaining.isEmpty) {
      print('Playback download cache cleared');
    } else {
      print(
        'Playback download cache clear incomplete '
        '(${remaining.length} left): ${remaining.join(', ')}',
      );
    }
  }

  /// Wipe [cacheDirectory], retrying locked files (common on Windows).
  ///
  /// Returns paths that could not be deleted.
  static Future<List<String>> wipeCacheDirectory({
    List<String> extraPaths = const [],
  }) async {
    final dir = cacheDirectory();
    final failed = <String>{};

    Future<void> tryDeletePath(String path) async {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return;
      try {
        if (type == FileSystemEntityType.directory) {
          await Directory(path).delete(recursive: true);
        } else {
          await File(path).delete();
        }
      } catch (_) {
        failed.add(path);
      }
    }

    for (var attempt = 0; attempt < 8; attempt++) {
      failed.clear();
      if (dir.existsSync()) {
        try {
          final entities = dir.listSync();
          for (final entity in entities) {
            await tryDeletePath(entity.path);
          }
        } catch (error) {
          print('List cache dir failed: $error');
        }
      }
      for (final path in extraPaths) {
        await tryDeletePath(path);
      }

      // Prefer removing the whole directory when empty-ish.
      if (dir.existsSync()) {
        try {
          final left = dir.listSync();
          if (left.isEmpty) {
            await dir.delete(recursive: true);
          }
        } catch (_) {}
      }

      final stillThere = <String>[];
      if (dir.existsSync()) {
        try {
          stillThere.addAll(dir.listSync().map((e) => e.path));
        } catch (_) {}
      }
      for (final path in extraPaths) {
        if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
          stillThere.add(path);
        }
      }

      if (stillThere.isEmpty) {
        return const [];
      }

      failed.addAll(stillThere);
      await Future<void>.delayed(Duration(milliseconds: 50 * (attempt + 1)));
    }

    return failed.toList()..sort();
  }

  static Future<bool> _deleteWithRetry(String path) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      try {
        final f = File(path);
        if (!f.existsSync()) return true;
        await f.delete();
        return true;
      } catch (_) {
        await Future<void>.delayed(Duration(milliseconds: 40 * (attempt + 1)));
      }
    }
    return false;
  }
}

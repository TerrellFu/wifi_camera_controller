import 'dart:convert';
import 'dart:typed_data';

import 'camera_protocol_config.dart';
import 'camera_tcp_client.dart';

/// Cached file metadata + optional JPEG thumb (keyed by path + LS fingerprint).
class _CachedVideo {
  _CachedVideo({
    required this.fingerprint,
    required this.entry,
    this.thumbJpeg,
  });

  /// From LS listing meta, e.g. `41943040 bytes|2026-08-04 10:57:24`.
  final String fingerprint;
  final Map<String, dynamic> entry;
  Uint8List? thumbJpeg;
}

/// Builds Playback catalog via Camera-X1 FolderList / LS / info / thumb protocol.
///
/// Keeps an in-memory catalog so re-entry only re-LSes and re-fetches 1026 for
/// new / changed / deleted files. Supports [limit] for first-screen UX.
class PlaybackCatalogService {
  PlaybackCatalogService(this._tcp);

  final CameraTcpClient _tcp;

  bool _entered = false;

  /// path → cached entry (invalidated when LS fingerprint changes).
  final Map<String, _CachedVideo> _cache = {};

  /// Paths the camera lists but rejects for info/thumb (rval -25 / -1).
  final Set<String> _unreadablePaths = {};

  bool get isEntered => _entered;

  /// Result of the most recent [fetchIndex] call (for HTTP response metadata).
  bool lastListingComplete = true;
  int lastListedTotal = 0;

  /// Coalesce bursty index polls (UI + E2E) within a short window.
  List<_ListedVideo>? _listCache;
  DateTime? _listCacheAt;
  bool _listCacheComplete = false;
  static const _listCacheTtl = Duration(seconds: 30);

  void clearCache() {
    _cache.clear();
    _unreadablePaths.clear();
    _listCache = null;
    _listCacheAt = null;
    _listCacheComplete = false;
    print('Playback cache cleared');
  }

  /// Drop LS listing (+ unreadable blacklist) so the next index hits the camera.
  ///
  /// Call after record stop / clock change — keeps per-file thumb cache for
  /// existing clips. Clears [_unreadablePaths] so a file that failed info/thumb
  /// while still being written is not permanently hidden.
  void invalidateListing() {
    _listCache = null;
    _listCacheAt = null;
    _listCacheComplete = false;
    _unreadablePaths.clear();
    print('Playback listing cache invalidated');
  }

  /// Drop one path (and its thumb) after a successful camera delete.
  void removeCachedPath(String remotePath) {
    if (remotePath.isEmpty) return;
    _cache.remove(remotePath);
    _unreadablePaths.remove(remotePath);
    print('Playback cache removed $remotePath');
  }

  /// Delete a media file on camera (msg_id 1281).
  ///
  /// When the last file in a date folder is removed, the camera deletes that
  /// empty folder itself — do **not** follow up with msg_id 2056.
  /// Use [deleteFolder] (2056) only to delete an entire folder explicitly.
  Future<void> deleteVideo(String remotePath) async {
    final path = remotePath.trim();
    if (path.isEmpty) {
      throw StateError('Missing path');
    }

    await _tcp.sendDeleteFile(path);
    removeCachedPath(path);
    _listCache = null;
    _listCacheAt = null;
    _listCacheComplete = false;
  }

  /// Delete an entire date folder on camera (msg_id 2056).
  ///
  /// [folderPath] must be like `/tmp/SD0/VIDEOS/01-01-2026` (no trailing `/`).
  Future<void> deleteFolder(String folderPath) async {
    var path = folderPath.trim();
    if (path.isEmpty) {
      throw StateError('Missing folder path');
    }
    while (path.endsWith('/') && path.length > 1) {
      path = path.substring(0, path.length - 1);
    }
    await _tcp.sendDeleteFolder(path);
    final prefix = '$path/';
    final stale = _cache.keys.where((p) => p.startsWith(prefix)).toList();
    for (final p in stale) {
      removeCachedPath(p);
    }
    _listCache = null;
    _listCacheAt = null;
    _listCacheComplete = false;
  }

  Future<void> enter() async {
    if (_entered) return;
    var response = await _tcp.sendFolderList('FolderList_Enter');
    var rval = _asInt(response['rval'] ?? response['Rval']);
    // -4: often "already in mode" / busy — recover with Exit → settle → Enter.
    if (rval != null && rval != 0) {
      print('FolderList_Enter rval=$rval — recovering via Exit/Enter');
      try {
        // Only Exit if camera has reached idle (or already there).
        if (_tcp.operatingState != 'prerecording') {
          try {
            await _tcp.ensureIdleBeforeExit(
              timeout: const Duration(seconds: 5),
            );
          } catch (_) {}
          if (_tcp.operatingState == 'idle') {
            await _tcp.sendFolderList('FolderList_Exit');
            try {
              await _tcp.waitForStateChange(
                'prerecording',
                timeout: const Duration(seconds: 8),
              );
            } catch (_) {}
          }
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 400));
      response = await _tcp.sendFolderList('FolderList_Enter');
      rval = _asInt(response['rval'] ?? response['Rval']);
    }
    if (rval != null && rval != 0) {
      throw StateError('FolderList_Enter failed: $response');
    }
    // Camera notifies idle after leaving prerecording into FolderList mode.
    await _tcp.waitForStateChange(
      'idle',
      timeout: const Duration(seconds: 10),
    );
    _entered = true;
  }

  Future<void> exit() async {
    try {
      // Only Exit after a real FolderList session (idle). Never block health
      // probes or "not entered" calls waiting for an idle that will never come.
      if (!_entered && _tcp.operatingState != 'idle') {
        print(
          'FolderList_Exit skipped — entered=$_entered '
          'state=${_tcp.operatingState ?? "unknown"}',
        );
        return;
      }
      // Must see idle after FolderList_Enter before Exit.
      await _tcp.ensureIdleBeforeExit();
      final response = await _tcp.sendFolderList('FolderList_Exit');
      if (!_rvalOk(response)) {
        print('FolderList_Exit rval != 0: $response');
      }
      // Camera returns to prerecording — required before Record / Adjust.
      await _tcp.waitForStateChange(
        'prerecording',
        timeout: const Duration(seconds: 10),
      );
    } catch (error) {
      print('FolderList_Exit error: $error');
      rethrow;
    } finally {
      _entered = false;
    }
  }

  /// Ensure camera is in `prerecording` (safe for Record / Window Adjust).
  ///
  /// If still in FolderList / `idle`, sends Exit and waits for the notification.
  Future<void> ensurePrerecording() async {
    if (_tcp.operatingState == 'prerecording') {
      _entered = false;
      return;
    }
    if (_tcp.operatingState == 'recording') {
      throw StateError(
        'Camera is recording (state=recording) — stop before Record/Adjust',
      );
    }
    if (_entered || _tcp.operatingState == 'idle') {
      print(
        'ensurePrerecording: leaving playback '
        '(entered=$_entered state=${_tcp.operatingState})',
      );
      await exit();
      return;
    }
    // Unknown — try Exit once so a stuck idle session recovers.
    print(
      'ensurePrerecording: state=${_tcp.operatingState ?? "unknown"} — try Exit',
    );
    try {
      await _tcp.ensureIdleBeforeExit(timeout: const Duration(seconds: 5));
      await _tcp.sendFolderList('FolderList_Exit');
      await _tcp.waitForStateChange(
        'prerecording',
        timeout: const Duration(seconds: 8),
      );
    } catch (error) {
      print('ensurePrerecording warn: $error');
      if (_tcp.operatingState != 'prerecording') {
        throw StateError(
          'Camera not in prerecording (state=${_tcp.operatingState}) — '
          'Record/Adjust unsafe: $error',
        );
      }
    } finally {
      _entered = false;
    }
  }

  /// Fetch one JPEG thumb (msg_id 1025 + outbound TCP to camera :8787).
  ///
  /// Does **not** call [enter] — FolderList_Enter is optional for LS/thumb and
  /// can make thumbs less stable. Callers that need playback mode should enter
  /// separately (e.g. Flutter background after first screen).
  Future<Uint8List?> fetchThumb(String remotePath) async {
    final cached = _cache[remotePath];
    if (cached?.thumbJpeg != null && cached!.thumbJpeg!.isNotEmpty) {
      print('Thumb cache hit $remotePath (${cached.thumbJpeg!.length} bytes)');
      return cached.thumbJpeg;
    }
    final jpeg = await _tcp.sendGetThumb(remotePath);
    if (jpeg != null && jpeg.isNotEmpty) {
      if (cached != null) {
        cached.thumbJpeg = jpeg;
      } else {
        // Seed a minimal cache entry so re-fetch hits without a prior index/info.
        _cache[remotePath] = _CachedVideo(
          fingerprint: '',
          entry: {
            'id': remotePath,
            'remote_path': remotePath,
            'name': remotePath.split('/').last,
            'duration_sec': 0,
            'resolution': '—',
            'frame_rate': '',
            'size': 0,
            'date': '',
            'folder_date': '',
            'downloaded': false,
          },
          thumbJpeg: jpeg,
        );
      }
    }
    return jpeg;
  }

  /// Thumb + file-info for a Playback cell. Returns null if info/thumb fails
  /// (unreadable listing entries — omit from UI to avoid holes).
  Future<Map<String, dynamic>?> fetchThumbWithMeta(String remotePath) async {
    if (_unreadablePaths.contains(remotePath)) return null;

    final cached = _cache[remotePath];
    Map<String, dynamic>? infoEntry;
    if (cached != null &&
        cached.fingerprint.isNotEmpty &&
        (_asInt(cached.entry['duration_sec']) ?? 0) > 0) {
      infoEntry = Map<String, dynamic>.from(cached.entry);
    } else {
      Map<String, dynamic> info;
      try {
        info = await _tcp.sendFileInfo(remotePath);
      } catch (error) {
        print('Thumb+meta info failed $remotePath: $error');
        // Do not blacklist on transient errors (file still closing after record).
        return null;
      }
      if (!_rvalOk(info)) {
        print('Thumb+meta info rval!=0 $remotePath: $info');
        // Permanent camera reject (e.g. rval -25) — skip future probes.
        _unreadablePaths.add(remotePath);
        return null;
      }
      infoEntry = {
        'id': remotePath,
        'name': _stripExtension(remotePath.split('/').last),
        'duration_sec': _asInt(info['duration']) ?? 0,
        'resolution': () {
          final r = '${info['resolution'] ?? ''}'.trim();
          return r.isEmpty ? '—' : r;
        }(),
        'size': _asInt(info['size']) ?? cached?.entry['size'] ?? 0,
        'date': '${info['date'] ?? ''}',
        'remote_path': remotePath,
      };
    }

    Uint8List? jpeg = cached?.thumbJpeg;
    if (jpeg == null || jpeg.isEmpty) {
      jpeg = await _tcp.sendGetThumb(remotePath);
    }
    if (jpeg == null ||
        jpeg.length < 4 ||
        jpeg[0] != 0xff ||
        jpeg[1] != 0xd8) {
      print('Thumb+meta thumb failed $remotePath');
      // Info ok but thumb failed — still treat as skip for progressive reveal.
      return null;
    }

    _cache[remotePath] = _CachedVideo(
      fingerprint: cached?.fingerprint ?? '',
      entry: {
        ...?cached?.entry,
        ...infoEntry,
      },
      thumbJpeg: jpeg,
    );

    return {
      'success': true,
      'path': remotePath,
      'size': infoEntry['size'],
      'duration_sec': infoEntry['duration_sec'],
      'resolution': infoEntry['resolution'],
      'date': infoEntry['date'],
      'thumbnail_base64': base64Encode(jpeg),
    };
  }

  /// Light catalog: LS only (path / name / folder_date / listing size).
  ///
  /// No FolderList_Enter, no file-info (1026), no thumbs. Used for Playback
  /// index + viewport windowing; Flutter loads thumbs for visible cells only.
  Future<List<Map<String, dynamic>>> fetchIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    final vw = viewportWidth;
    final vh = viewportHeight;
    final useViewport = vw != null && vh != null && vw > 0 && vh > 0;

    const probeCap = 36;
    final int? stopAfter;
    if (useViewport) {
      stopAfter = probeCap;
    } else if (limit != null && limit > 0) {
      final start = (offset != null && offset > 0) ? offset : 0;
      stopAfter = start + limit;
    } else {
      stopAfter = null;
    }

    final listed = await _listVideos(stopAfter: stopAfter);
    final listingComplete =
        stopAfter == null || listed.length < stopAfter;
    var start = (offset != null && offset > 0) ? offset : 0;
    if (start > listed.length) start = listed.length;

    var takeCount = listed.length - start;
    if (listed.isEmpty) {
      print('Playback index: listed=0 (empty)');
      return const [];
    }
    if (useViewport) {
      // Return all probed paths. Viewport only caps LS depth (stopAfter);
      // slicing here forced Flutter to run a second full LS for small libs.
      takeCount = listed.length;
      start = 0;
      print(
        'Playback index viewport '
        '${vw.toStringAsFixed(0)}x${vh.toStringAsFixed(0)} '
        '→ returning ${listed.length} (complete=$listingComplete)',
      );
    } else if (limit != null && limit > 0) {
      takeCount = takeCount < limit ? takeCount : limit;
    }

    final slice = listed.skip(start).take(takeCount);
    final byFolder = <String, List<Map<String, dynamic>>>{};
    final folderOrder = <String>[];

    for (final item in slice) {
      if (_unreadablePaths.contains(item.path)) continue;
      final entry = _entryFromListing(item);
      // Keep fingerprint in cache for quiet refresh diffs (no info yet).
      final existing = _cache[item.path];
      if (existing == null || existing.fingerprint != item.fingerprint) {
        _cache[item.path] = _CachedVideo(
          fingerprint: item.fingerprint,
          entry: Map<String, dynamic>.from(entry),
          thumbJpeg: existing?.thumbJpeg,
        );
      }
      byFolder.putIfAbsent(item.folderDate, () {
        folderOrder.add(item.folderDate);
        return <Map<String, dynamic>>[];
      }).add(entry);
    }

    // Within each date folder: newest shot name first (SHOT0036 before SHOT0035).
    // LS timestamps are not always reliable for shot order.
    for (final date in folderOrder) {
      _sortFolderEntriesByNameDesc(byFolder[date]!);
    }

    print(
      'Playback index: listed=${listed.length} returned=$takeCount '
      'offset=$start folders=${folderOrder.length} '
      'complete=$listingComplete (no enter/info/thumb)',
    );

    lastListingComplete = listingComplete;
    lastListedTotal = listed.length;

    return [
      for (final date in folderOrder)
        {
          'date': date,
          'videos': byFolder[date],
        },
    ];
  }

  /// Sort folder videos by file name descending (zero-padded SHOT#### works).
  static void _sortFolderEntriesByNameDesc(List<Map<String, dynamic>> videos) {
    videos.sort((a, b) {
      final na = '${a['file_name'] ?? a['name'] ?? ''}'.toLowerCase();
      final nb = '${b['file_name'] ?? b['name'] ?? ''}'.toLowerCase();
      final byName = nb.compareTo(na);
      if (byName != 0) return byName;
      return '${b['remote_path']}'.compareTo('${a['remote_path']}');
    });
  }

  /// Time file-info + thumb for the newest readable videos (no cache reuse).
  ///
  /// Returns a JSON-serializable map with per-sample and summary stats.
  /// Waits [settleAfterEnter] after FolderList_Enter before LS / info / thumb
  /// (camera often needs a moment after enter — reduces first-request spikes).
  Future<Map<String, dynamic>> runTimingBench({
    int count = 10,
    Duration settleAfterEnter = const Duration(seconds: 1),
  }) async {
    final didEnter = !_entered;
    if (!_entered) {
      await enter();
    }
    if (settleAfterEnter > Duration.zero) {
      print(
        'Playback bench: settle ${settleAfterEnter.inMilliseconds}ms '
        'after enter (freshEnter=$didEnter)',
      );
      await Future<void>.delayed(settleAfterEnter);
    }

    final listed = await _listVideos(stopAfter: mathMax(count * 3, 24));
    final samples = <Map<String, dynamic>>[];
    final skipped = <Map<String, dynamic>>[];

    for (final item in listed) {
      if (samples.length >= count) break;
      if (_unreadablePaths.contains(item.path)) continue;

      final infoSw = Stopwatch()..start();
      final info = await _tcp.sendFileInfo(item.path);
      infoSw.stop();
      if (!_rvalOk(info)) {
        _unreadablePaths.add(item.path);
        skipped.add({
          'name': item.name,
          'path': item.path,
          'reason': 'info',
          'rval': info['rval'] ?? info['Rval'],
          'info_ms': infoSw.elapsedMicroseconds / 1000.0,
        });
        continue;
      }

      final thumbSw = Stopwatch()..start();
      final jpeg = await _tcp.sendGetThumb(item.path);
      thumbSw.stop();
      if (jpeg == null ||
          jpeg.length < 4 ||
          jpeg[0] != 0xff ||
          jpeg[1] != 0xd8) {
        skipped.add({
          'name': item.name,
          'path': item.path,
          'reason': 'thumb',
          'thumb_ms': thumbSw.elapsedMicroseconds / 1000.0,
        });
        continue;
      }

      final b64Sw = Stopwatch()..start();
      final b64 = base64Encode(jpeg);
      b64Sw.stop();

      // Seed cache so a follow-up UI load can reuse these JPEGs.
      _cache[item.path] = _CachedVideo(
        fingerprint: item.fingerprint,
        entry: {
          'id': item.path,
          'name': _stripExtension(item.name),
          'file_name': item.name,
          'duration_sec': _asInt(info['duration']) ?? 0,
          'resolution': '${info['resolution'] ?? '—'}',
          'frame_rate': '',
          'size': _asInt(info['size']) ?? item.listingSize ?? 0,
          'remote_path': item.path,
          'date': '${info['date'] ?? ''}',
          'folder_date': item.folderDate,
          'downloaded': false,
        },
        thumbJpeg: jpeg,
      );

      samples.add({
        'name': item.name,
        'path': item.path,
        'jpeg_bytes': jpeg.length,
        'info_ms': infoSw.elapsedMicroseconds / 1000.0,
        'thumb_ms': thumbSw.elapsedMicroseconds / 1000.0,
        'b64_ms': b64Sw.elapsedMicroseconds / 1000.0,
        'b64_chars': b64.length,
      });
    }

    List<double> col(String key) => [
          for (final s in samples) (s[key] as num).toDouble(),
        ];

    return {
      'success': true,
      'n': samples.length,
      'settle_after_enter_ms': settleAfterEnter.inMilliseconds,
      'fresh_enter': didEnter,
      'samples': samples,
      'skipped': skipped,
      'summary': {
        'info_ms': _timingStats(col('info_ms')),
        'thumb_ms': _timingStats(col('thumb_ms')),
        'b64_ms': _timingStats(col('b64_ms')),
        'sum_ms': _timingStats([
          for (final s in samples)
            (s['info_ms'] as num) +
                (s['thumb_ms'] as num) +
                (s['b64_ms'] as num),
        ].map((e) => e.toDouble())),
        'jpeg_bytes': _timingStats(
          col('jpeg_bytes'),
        ),
      },
    };
  }

  static Map<String, double> _timingStats(Iterable<double> values) {
    final list = values.toList()..sort();
    if (list.isEmpty) {
      return {'avg': 0, 'p50': 0, 'p95': 0, 'min': 0, 'max': 0};
    }
    double pct(double p) {
      if (list.length == 1) return list.first;
      final idx = (p * (list.length - 1)).clamp(0, list.length - 1);
      final lo = idx.floor();
      final hi = idx.ceil();
      if (lo == hi) return list[lo];
      final t = idx - lo;
      return list[lo] * (1 - t) + list[hi] * t;
    }

    final avg = list.fold<double>(0, (a, b) => a + b) / list.length;
    return {
      'avg': avg,
      'p50': pct(0.50),
      'p95': pct(0.95),
      'min': list.first,
      'max': list.last,
    };
  }

  static int mathMax(int a, int b) => a > b ? a : b;

  /// List folders + files (newest first).
  ///
  /// [limit]: fixed newest-N cap.
  /// [viewportWidth]/[viewportHeight]: when set (first screen), LS a bit ahead
  /// then keep only enough videos to fill that body — accounts for multiple
  /// date headers (real camera data often spans several folders in the newest
  /// slice).
  Future<List<Map<String, dynamic>>> fetchCatalog({
    bool fetchThumbnails = false,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
    bool requireEnter = true,
  }) async {
    // Full catalog with file-info historically needed FolderList mode; first
    // screen / index paths should use [fetchIndex] instead. Keep enter for
    // compatibility when [requireEnter] (default).
    if (requireEnter && !_entered) {
      await enter();
    }

    final vw = viewportWidth;
    final vh = viewportHeight;
    final useViewport = vw != null && vh != null && vw > 0 && vh > 0;

    // Probe enough files to cover multi-folder headers on first paint.
    const probeCap = 36;
    final int? stopAfter;
    if (useViewport) {
      stopAfter = probeCap;
    } else if (limit != null && limit > 0) {
      stopAfter = limit;
    } else {
      stopAfter = null;
    }

    final listed = await _listVideos(stopAfter: stopAfter);
    final livePaths = listed.map((e) => e.path).toSet();

    // Only prune deletions on a full scan — partial LS must not drop older cache.
    final partial = stopAfter != null;
    if (!partial) {
      final stale = _cache.keys.where((p) => !livePaths.contains(p)).toList();
      for (final path in stale) {
        _cache.remove(path);
        print('Playback cache drop deleted $path');
      }
    }

    var takeCount = listed.length;
    if (listed.isEmpty) {
      print('Playback: listed 0 file(s) (empty)');
      return const [];
    }
    if (useViewport) {
      final fill = _countToFillViewport(
        listed: listed,
        width: vw,
        height: vh,
      );
      // Multi-folder headers make fill under-count; slack so rest-catalog
      // cannot grow extra rows into the first viewport.
      const minFirstScreen = 18;
      const rowSlack = 9; // ~3 grid rows
      takeCount = fill < minFirstScreen ? minFirstScreen : fill;
      takeCount += rowSlack;
      takeCount = takeCount.clamp(1, listed.length);
      print(
        'Playback viewport '
        '${vw.toStringAsFixed(0)}x${vh.toStringAsFixed(0)} '
        '→ fill=$fill firstBatch=$takeCount (probed ${listed.length})',
      );
    } else if (limit != null && limit > 0) {
      takeCount = listed.length < limit ? listed.length : limit;
    }

    final firstScreen = useViewport || (limit != null && limit > 0);
    print(
      'Playback: listed ${listed.length} file(s)'
      '${partial ? " (early-stop)" : ""}, '
      'want=${firstScreen ? takeCount : "all"}, cache=${_cache.length}',
    );

    final byFolder = <String, List<Map<String, dynamic>>>{};
    final folderOrder = <String>[];

    var cacheHits = 0;
    var infoFetches = 0;
    var skippedUnreadable = 0;

    // First screen: walk newest→older until we have [takeCount] *readable*
    // videos with thumbs when possible. LS can list files the camera cannot
    // open (info rval=-25 / thumb rval=-1); including those as empty cells
    // made a hole in the grid, then the full catalog dropped them and the
    // next row slid up — looked like "row 4 waits, then appears".
    final int? want = firstScreen ? takeCount : null;
    var added = 0;

    for (final item in listed) {
      if (want != null && added >= want) break;
      if (_unreadablePaths.contains(item.path)) {
        skippedUnreadable++;
        continue;
      }

      final cached = _cache[item.path];
      Map<String, dynamic> entry;
      if (cached != null && cached.fingerprint == item.fingerprint) {
        entry = Map<String, dynamic>.from(cached.entry);
        cacheHits++;
        final thumb = cached.thumbJpeg;
        if (thumb != null && thumb.isNotEmpty) {
          entry['thumbnail_base64'] = base64Encode(thumb);
        }
      } else if (firstScreen) {
        entry = _entryFromListing(item);
        infoFetches++;
      } else {
        if (cached != null) {
          print('Playback cache stale ${item.path} — re-fetch info');
        }
        final built = await _fetchInfoEntry(item);
        if (built == null) {
          _unreadablePaths.add(item.path);
          skippedUnreadable++;
          continue;
        }
        entry = built;
        infoFetches++;
        _cache[item.path] = _CachedVideo(
          fingerprint: item.fingerprint,
          entry: Map<String, dynamic>.from(entry),
          thumbJpeg: cached?.thumbJpeg,
        );
      }

      var hasThumb = entry['thumbnail_base64'] != null &&
          '${entry['thumbnail_base64']}'.isNotEmpty;

      if (firstScreen && !hasThumb) {
        try {
          final jpeg = await fetchThumb(item.path);
          if (jpeg != null && jpeg.isNotEmpty) {
            entry['thumbnail_base64'] = base64Encode(jpeg);
            hasThumb = true;
            _cache[item.path] = _CachedVideo(
              fingerprint: item.fingerprint,
              entry: Map<String, dynamic>.from(entry)..remove('thumbnail_base64'),
              thumbJpeg: jpeg,
            );
          }
        } catch (error) {
          print('First-screen thumb skip ${item.path}: $error');
        }
      } else if (fetchThumbnails && !hasThumb) {
        try {
          final jpeg = await fetchThumb(item.path);
          if (jpeg != null && jpeg.isNotEmpty) {
            entry['thumbnail_base64'] = base64Encode(jpeg);
            hasThumb = true;
          }
        } catch (error) {
          print('Thumb failed ${item.path}: $error');
        }
      }

      // Still no thumb on first screen → verify the file is readable. If the
      // camera rejects info (-25) and thumb (-1), omit it so the grid has no hole.
      if (firstScreen && !hasThumb) {
        final built = await _fetchInfoEntry(item);
        infoFetches++;
        if (built == null) {
          _unreadablePaths.add(item.path);
          skippedUnreadable++;
          print('Playback skip unreadable (no thumb/info) ${item.path}');
          continue;
        }
        entry = built;
        _cache[item.path] = _CachedVideo(
          fingerprint: item.fingerprint,
          entry: Map<String, dynamic>.from(entry),
          thumbJpeg: null,
        );
        // Readable but no JPEG — keep cell (placeholder); rare.
      }

      final folderDate = entry['folder_date']?.toString() ?? item.folderDate;
      byFolder.putIfAbsent(folderDate, () {
        folderOrder.add(folderDate);
        return <Map<String, dynamic>>[];
      }).add(entry);
      added++;
    }

    for (final date in folderOrder) {
      _sortFolderEntriesByNameDesc(byFolder[date]!);
    }

    print(
      'Playback catalog: cacheHits=$cacheHits infoFetches=$infoFetches '
      'added=$added skippedUnreadable=$skippedUnreadable '
      'folders=${folderOrder.length}',
    );

    return [
      for (final date in folderOrder)
        {
          'date': date,
          'videos': byFolder[date],
        },
    ];
  }

  /// How many newest videos are needed so list content reaches [height].
  /// Mirrors PlaybackPage: pad + (date title + gap + rows + section)…
  static int _countToFillViewport({
    required List<_ListedVideo> listed,
    required double width,
    required double height,
  }) {
    const listPadding = 16.0;
    const gridSpacing = 8.0;
    const folderTitleHeight = 16.0;
    const folderTitleGap = 10.0;
    const folderSectionBottom = 20.0;
    const crossAxisCount = 3;

    if (listed.isEmpty || width <= 0 || height <= 0) return 0;

    final gridWidth = width - listPadding * 2;
    final cell = (gridWidth - gridSpacing * (crossAxisCount - 1)) /
        crossAxisCount;
    if (cell < 8) return listed.isEmpty ? 0 : listed.length.clamp(1, 24);

    var y = listPadding;
    String? folder;
    var inFolder = 0;

    void flushFolder({required bool addSectionBottom}) {
      if (folder == null || inFolder <= 0) return;
      final rows = (inFolder + crossAxisCount - 1) ~/ crossAxisCount;
      y += folderTitleHeight + folderTitleGap;
      y += rows * cell;
      if (rows > 1) y += (rows - 1) * gridSpacing;
      if (addSectionBottom) y += folderSectionBottom;
    }

    for (var i = 0; i < listed.length; i++) {
      final item = listed[i];
      if (folder != item.folderDate) {
        flushFolder(addSectionBottom: true);
        folder = item.folderDate;
        inFolder = 0;
      }
      inFolder++;

      // Height if we stop after this video (no trailing section yet).
      final rows = (inFolder + crossAxisCount - 1) ~/ crossAxisCount;
      var probe = y + folderTitleHeight + folderTitleGap;
      probe += rows * cell;
      if (rows > 1) probe += (rows - 1) * gridSpacing;
      probe += listPadding;

      // Include a half-row buffer so the bottom thumb isn't cut off empty.
      if (probe >= height + cell * 0.5) {
        return i + 1;
      }
    }
    return listed.length;
  }

  /// LS folders (newest first). If [stopAfter] is set, stop after that many
  /// video files — used for first-screen so we do not walk every date folder.
  Future<List<_ListedVideo>> _listVideos({int? stopAfter}) async {
    final now = DateTime.now();
    final cacheAge = _listCacheAt == null
        ? null
        : now.difference(_listCacheAt!);
    if (_listCache != null &&
        _listCacheComplete &&
        cacheAge != null &&
        cacheAge < _listCacheTtl &&
        (stopAfter == null || _listCache!.length <= stopAfter)) {
      print(
        'Playback: LS cache hit (${_listCache!.length} files, '
        '${cacheAge.inMilliseconds}ms old)',
      );
      return List<_ListedVideo>.from(_listCache!);
    }

    final root = await _tcp.sendLs(CameraProtocolConfig.videosRoot);
    if (!_rvalOk(root)) {
      throw StateError('LS folders failed: $root');
    }

    final folders = _parseListing(root['listing'])
      ..sort((a, b) => b.stamp.compareTo(a.stamp));

    final listed = <_ListedVideo>[];
    for (final folder in folders) {
      if (stopAfter != null && listed.length >= stopAfter) {
        print(
          'Playback: early-stop LS after ${listed.length} file(s) '
          '(need $stopAfter)',
        );
        break;
      }

      final folderKey =
          folder.name.endsWith('/') ? folder.name : '${folder.name}/';
      final folderPath = '${CameraProtocolConfig.videosRoot}$folderKey';
      final displayDate = _displayFolderDate(folderKey, folder.stamp);
      print('Playback: listing files in $folderPath');

      Map<String, dynamic> filesResp;
      try {
        filesResp = await _tcp.sendLs('$folderPath -D -S');
      } catch (error) {
        print('LS files failed for $folderPath: $error');
        continue;
      }
      if (!_rvalOk(filesResp)) {
        print('LS files rval!=0 for $folderPath: $filesResp');
        continue;
      }

      final files = _parseListing(filesResp['listing'])
          .where((e) => _isVideoName(e.name))
          .toList()
        // Shot name desc within folder (SHOT0036 before SHOT0035). Timestamps
        // from LS are not always aligned with shot numbers.
        ..sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));

      for (final file in files) {
        listed.add(
          _ListedVideo(
            path: '$folderPath${file.name}',
            name: file.name,
            fingerprint: file.meta,
            stamp: file.stamp,
            folderDate: displayDate,
            listingSize: _sizeFromListingMeta(file.meta),
          ),
        );
        if (stopAfter != null && listed.length >= stopAfter) break;
      }
    }

    // Folder order: newest folder first. Within each folder keep name order
    // from above (do not re-sort globally by stamp — that buried SHOT0036).
    listed.sort((a, b) {
      final byFolder = b.folderDate.compareTo(a.folderDate);
      if (byFolder != 0) return byFolder;
      return b.name.toLowerCase().compareTo(a.name.toLowerCase());
    });

    final complete = stopAfter == null || listed.length < stopAfter;
    _listCache = List<_ListedVideo>.from(listed);
    _listCacheAt = now;
    _listCacheComplete = complete;

    return listed;
  }

  Future<Map<String, dynamic>?> _fetchInfoEntry(_ListedVideo item) async {
    Map<String, dynamic> info;
    try {
      info = await _tcp.sendFileInfo(item.path);
    } catch (error) {
      print('File info failed ${item.path}: $error');
      return null;
    }
    if (!_rvalOk(info)) {
      print('File info rval!=0 ${item.path}: $info');
      return null;
    }

    final durationSec = _asInt(info['duration']) ?? 0;
    final size = _asInt(info['size']) ?? item.listingSize ?? 0;
    final resolution = '${info['resolution'] ?? ''}'.trim();
    final date = '${info['date'] ?? item.fingerprint}'.trim();

    return {
      'id': item.path,
      'name': _stripExtension(item.name),
      'file_name': item.name,
      'duration_sec': durationSec,
      'resolution': resolution.isEmpty ? '—' : resolution,
      'frame_rate': '',
      'size': size,
      'remote_path': item.path,
      'date': date,
      'folder_date': item.folderDate,
      'thumbnail_base64': null,
      'downloaded': false,
    };
  }

  /// Listing-only stub (no msg_id 1026) for first-screen latency.
  static Map<String, dynamic> _entryFromListing(_ListedVideo item) {
    final datePart = item.fingerprint.contains('|')
        ? item.fingerprint.split('|').last.trim()
        : item.fingerprint;
    return {
      'id': item.path,
      'name': _stripExtension(item.name),
      'file_name': item.name,
      'duration_sec': 0,
      'resolution': '—',
      'frame_rate': '',
      'size': item.listingSize ?? 0,
      'remote_path': item.path,
      'date': datePart,
      'folder_date': item.folderDate,
      'thumbnail_base64': null,
      'downloaded': false,
    };
  }

  static bool _rvalOk(Map<String, dynamic> response) {
    final rval = response['rval'] ?? response['Rval'];
    if (rval == null) return true;
    if (rval is num) return rval.toInt() == 0;
    return int.tryParse('$rval') == 0;
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }

  static bool _isVideoName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.lrv');
  }

  static String _stripExtension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return name;
    return name.substring(0, dot);
  }

  static int? _sizeFromListingMeta(String meta) {
    final match =
        RegExp(r'^(\d+)\s*bytes', caseSensitive: false).firstMatch(meta);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static String _displayFolderDate(String folderName, DateTime stamp) {
    final cleaned = folderName.replaceAll('/', '');
    final m = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(cleaned);
    if (m != null) {
      return '${m.group(3)}-${m.group(1)}-${m.group(2)}';
    }
    return '${stamp.year.toString().padLeft(4, '0')}-'
        '${stamp.month.toString().padLeft(2, '0')}-'
        '${stamp.day.toString().padLeft(2, '0')}';
  }

  static List<_ListingEntry> _parseListing(Object? listing) {
    if (listing is! List) return const [];
    final out = <_ListingEntry>[];
    for (final item in listing) {
      if (item is! Map) continue;
      if (item.isEmpty) continue;
      final key = item.keys.first.toString();
      final value = item[key]?.toString() ?? '';
      final name = key.trim();
      if (name.isEmpty || name == '.' || name == '..') continue;
      out.add(
        _ListingEntry(
          name: name.endsWith('/') ? name : name,
          meta: value,
          stamp: _parseStamp(value),
        ),
      );
    }
    return out;
  }

  static DateTime _parseStamp(String raw) {
    var text = raw.trim();
    final pipe = text.lastIndexOf('|');
    if (pipe >= 0) text = text.substring(pipe + 1).trim();
    final normalized = text.replaceFirst(' ', 'T');
    final parsed = DateTime.tryParse(normalized);
    if (parsed != null) return parsed;
    final m = RegExp(
      r'(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})',
    ).firstMatch(text);
    if (m != null) {
      return DateTime(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
        int.parse(m.group(4)!),
        int.parse(m.group(5)!),
        int.parse(m.group(6)!),
      );
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class _ListedVideo {
  const _ListedVideo({
    required this.path,
    required this.name,
    required this.fingerprint,
    required this.stamp,
    required this.folderDate,
    required this.listingSize,
  });

  final String path;
  final String name;
  final String fingerprint;
  final DateTime stamp;
  final String folderDate;
  final int? listingSize;
}

class _ListingEntry {
  const _ListingEntry({
    required this.name,
    required this.meta,
    required this.stamp,
  });

  final String name;
  final String meta;
  final DateTime stamp;
}

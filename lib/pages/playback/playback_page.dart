import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../data/playback_memory_cache.dart';
import '../../models/video_model.dart';
import '../../models/video_download.dart';
import '../../widgets/playback_action_sheet.dart';
import '../../widgets/video_thumbnail.dart';

/// Video library — portrait only; date folders + 3-column virtualized grid.
///
/// - Index: LS stubs in memory (not painted until cell media is ready)
/// - Reveal: folder header + cell appear together once thumb+duration arrive
/// - Thumbs/meta: viewport ± prefetch window (priority queue + cancel + LRU)
/// - Enter: background after first reveal (for later playback)
class PlaybackPage extends StatefulWidget {
  const PlaybackPage({super.key});

  @override
  State<PlaybackPage> createState() => _PlaybackPageState();
}

class _PlaybackPageState extends State<PlaybackPage> {
  static const int _gridCrossAxisCount = 3;
  static const double _listPadding = 16;
  static const double _gridSpacing = 8;
  static const double _folderTitleHeight = 16;
  static const double _folderTitleGap = 10;
  static const double _folderSectionBottom = 20;

  static const int _defaultFirstScreenLimit = 15;
  static const double _prefetchScreens = 1.5;
  static const Duration _scrollDebounce = Duration(milliseconds: 80);

  final ScrollController _scrollController = ScrollController();

  /// Full LS index (may include stubs without thumb/duration).
  List<VideoFolder> _catalog = const [];
  List<_FlatItem> _catalogFlat = const [];

  /// Only cells ready to paint (have JPEG + preferably duration).
  List<VideoFolder> _folders = const [];
  List<_FlatItem> _flat = const [];

  final Set<String> _revealed = {};
  final Set<String> _skipped = {};

  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  var _exited = false;
  var _playbackEntered = false;
  int _thumbGen = 0;
  int _firstScreenLimit = _defaultFirstScreenLimit;
  double _viewportWidth = 390;
  double _viewportHeight = 724;
  /// True when the last viewport index response was a complete camera listing
  /// (no need for a follow-up full LS).
  bool _indexListingComplete = false;

  /// Probe cap used by Bridge viewport index — if we got fewer, listing is done.
  static const _indexProbeCap = 36;
  var _loadScheduled = false;
  var _firstScreenDone = false;
  var _afterFirstScreenStarted = false;

  Timer? _scrollDebounceTimer;
  var _thumbWorkerRunning = false;
  int _windowLo = 0;
  int _windowHi = 0;

  List<String> _thumbQueue = const [];
  final Set<String> _thumbInFlight = {};

  /// Multi-select mode for bulk download / delete.
  var _selectMode = false;
  final Set<String> _selectedPaths = {};
  var _openingVideo = false;

  int get _videoCount => _catalogFlat.length;
  int get _revealedCount => _revealed.length;
  bool get _hasSelection => _selectedPaths.isNotEmpty;

  int _folderTotalCount(String date) {
    for (final folder in _catalog) {
      if (folder.date == date) return folder.videos.length;
    }
    for (final folder in _folders) {
      if (folder.date == date) return folder.videos.length;
    }
    return 0;
  }

  double get _cellSize {
    final gridWidth = _viewportWidth - _listPadding * 2;
    return (gridWidth - _gridSpacing * (_gridCrossAxisCount - 1)) /
        _gridCrossAxisCount;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) LayoutOrientation.ensurePortrait(context);
    });
  }

  @override
  void dispose() {
    _scrollDebounceTimer?.cancel();
    _thumbGen++;
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    if (!_exited) {
      _exited = true;
      if (_playbackEntered) {
        unawaited(() async {
          try {
            final state = await AppDependencies.camera.exitPlayback();
            AppDependencies.cameraModeManager.applyWireState(
              state ?? 'prerecording',
            );
          } catch (_) {}
        }());
      }
    }
    super.dispose();
  }

  static int computeFirstScreenLimit({
    required double width,
    required double height,
  }) {
    if (width <= 0 || height <= 0) return _defaultFirstScreenLimit;

    final gridWidth = width - _listPadding * 2;
    final cell = (gridWidth - _gridSpacing * (_gridCrossAxisCount - 1)) /
        _gridCrossAxisCount;
    if (cell < 8) return _defaultFirstScreenLimit;

    var rowTop = _listPadding + _folderTitleHeight + _folderTitleGap;
    final bottom = height - _listPadding;
    var rows = 0;
    while (rows < 8) {
      if (rowTop >= bottom) break;
      rows++;
      rowTop += cell + _gridSpacing;
    }
    if (rows <= 0) rows = 1;
    return (rows * _gridCrossAxisCount).clamp(9, 24);
  }

  void _scheduleLoadIfNeeded(BoxConstraints constraints) {
    if (_loadScheduled) return;
    if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) return;
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return;
    _loadScheduled = true;
    _viewportWidth = constraints.maxWidth;
    _viewportHeight = constraints.maxHeight;
    _firstScreenLimit = computeFirstScreenLimit(
      width: _viewportWidth,
      height: _viewportHeight,
    );
    // ignore: avoid_print
    print(
      'Playback viewport=${_viewportWidth.toStringAsFixed(0)}x'
      '${_viewportHeight.toStringAsFixed(0)} '
      'singleFolderEstimate=$_firstScreenLimit',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_exited) unawaited(_load());
    });
  }

  Future<void> _load() async {
    final cached = PlaybackMemoryCache.folders;
    final hasCache = cached != null && cached.isNotEmpty;

    if (hasCache) {
      _catalog = _sortCatalogFolders(cached);
      _rebuildCatalogFlat();
      _revealed
        ..clear()
        ..addAll([
          for (final f in cached)
            for (final v in f.videos)
              if (v.hasJpegThumbnail && v.remotePath.isNotEmpty) v.remotePath,
        ]);
      _rebuildDisplay();
      _firstScreenDone = true;
      _afterFirstScreenStarted = true;
      setState(() {
        _loading = false;
        // Quiet index refresh — don't flash progress or bottom spinner when
        // cache already has a full painted grid.
        _loadingMore = false;
        _error = null;
      });
      _scheduleWindowFromScroll(immediate: true);
      unawaited(_backgroundEnter());
      unawaited(_refreshIndexQuietly());
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _error = null;
      });
    }

    try {
      final first = await AppDependencies.camera.getPlaybackIndex(
        viewportWidth: _viewportWidth,
        viewportHeight: _viewportHeight,
      );
      if (!mounted || _exited) return;
      final firstCount =
          first.fold<int>(0, (sum, f) => sum + f.videos.length);
      _indexListingComplete =
          AppDependencies.cameraService.playbackIndexListingComplete ??
              (firstCount < _indexProbeCap);
      // Keep viewport-based first-screen budget — do NOT inflate to the whole
      // index batch (batch includes slack rows). Inflating + skips prevented
      // firstScreenDone and spun an empty reveal loop.
      // ignore: avoid_print
      print(
        'Playback first index videos=$firstCount '
        'firstScreenBudget=$_firstScreenLimit '
        'listingComplete=$_indexListingComplete',
      );

      _catalog = _sortCatalogFolders(first);
      _rebuildCatalogFlat();
      _revealed.clear();
      _skipped.clear();
      _rebuildDisplay();

      // Empty camera: nothing to reveal — leave loading immediately.
      if (_catalogFlat.isEmpty) {
        _firstScreenDone = true;
        if (mounted) {
          setState(() {
            _loading = false;
            _loadingMore = false;
            _error = null;
          });
        }
        unawaited(_backgroundEnter());
        return;
      }

      // Keep spinner until the first complete cell reveals.
      _windowLo = 0;
      _windowHi = _firstScreenLimit.clamp(0, _catalogFlat.length);
      _rebuildThumbQueue();
      unawaited(_runThumbWorker());
      // Defer enter + full index until first screen is filled — they share the
      // exclusive TCP and were starving thumbs / hanging the UI.
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
        _catalog = const [];
        _folders = const [];
        _catalogFlat = const [];
        _flat = const [];
      });
    }
  }

  Future<void> _onFirstScreenComplete() async {
    if (_afterFirstScreenStarted || _exited) return;
    _afterFirstScreenStarted = true;
    // ignore: avoid_print
    print(
      'Playback first screen done revealed=$_revealedCount '
      'skipped=${_skipped.length}',
    );
    if (mounted) {
      // Only show bottom spinner when there are still cells to reveal.
      setState(() {
        _loadingMore = _revealedCount < _videoCount;
      });
    }
    // Keep revealing the rest of the current index while full LS runs later.
    _scheduleWindowFromScroll(immediate: true);
    if (_indexListingComplete) {
      // ignore: avoid_print
      print('Playback: skip full index (listing already complete)');
      if (mounted) {
        setState(() => _loadingMore = _revealedCount < _videoCount);
      }
    } else {
      await _loadFullIndex();
    }
    if (!mounted || _exited) return;
    unawaited(_backgroundEnter());
    _scheduleWindowFromScroll(immediate: true);
  }

  Future<void> _backgroundEnter() async {
    if (_playbackEntered || _exited) return;
    try {
      final enterState = await AppDependencies.camera.enterPlayback();
      if (_exited) {
        try {
          final exitState = await AppDependencies.camera.exitPlayback();
          AppDependencies.cameraModeManager.applyWireState(
            exitState ?? 'prerecording',
          );
        } catch (_) {}
        return;
      }
      _playbackEntered = true;
      AppDependencies.cameraModeManager.applyWireState(enterState ?? 'idle');
      // ignore: avoid_print
      print('Playback: background FolderList_Enter ok (camera idle)');
    } catch (error) {
      // ignore: avoid_print
      print('Playback: background enter failed: $error');
    }
  }

  Future<void> _loadFullIndex() async {
    if (!mounted || _exited) return;
    try {
      final all = await AppDependencies.camera.getPlaybackIndex();
      if (!mounted || _exited) return;
      _applyCatalogUpdate(all);
    } catch (error) {
      // ignore: avoid_print
      print('Playback full index failed: $error');
      if (!mounted || _exited) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<void> _refreshIndexQuietly() async {
    try {
      final all = await AppDependencies.camera.getPlaybackIndex();
      if (!mounted || _exited) return;
      _applyCatalogUpdate(all);
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      // ignore: avoid_print
      print('Playback refresh failed (showing cache): $error');
    }
  }

  void _applyCatalogUpdate(List<VideoFolder> next) {
    final merged = _mergePreserveEnrichment(_catalog, next);
    final sorted = _sortCatalogFolders(merged);
    final same = _sameCatalogPaths(_catalog, sorted);
    _catalog = sorted;
    _rebuildCatalogFlat();
    // Drop reveals for paths that disappeared.
    _revealed.removeWhere((p) => _catalogIndexOf(p) < 0);
    _rebuildDisplay();
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      // Empty or painted list both leave the initial spinner.
      _loading = false;
    });
    if (_folders.isNotEmpty) {
      PlaybackMemoryCache.save(_folders);
    } else {
      // Empty catalog — keep thumb/download maps; drop folder list only.
      PlaybackMemoryCache.save(const []);
    }
    if (same) {
      // ignore: avoid_print
      print('Playback index paths unchanged');
    }
    _scheduleWindowFromScroll(immediate: true);
  }

  /// Newest folder date first; within folder, shot name descending.
  static List<VideoFolder> _sortCatalogFolders(List<VideoFolder> input) {
    final folders = [
      for (final f in input)
        VideoFolder(
          date: f.date,
          videos: List<VideoFile>.from(f.videos)
            ..sort((a, b) {
              final byName = b.name.toLowerCase().compareTo(a.name.toLowerCase());
              if (byName != 0) return byName;
              return b.remotePath.compareTo(a.remotePath);
            }),
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return folders;
  }

  void _rebuildCatalogFlat() {
    final next = <_FlatItem>[];
    for (var fi = 0; fi < _catalog.length; fi++) {
      final folder = _catalog[fi];
      for (var vi = 0; vi < folder.videos.length; vi++) {
        next.add(_FlatItem(
          folderIndex: fi,
          videoIndex: vi,
          date: folder.date,
          path: folder.videos[vi].remotePath,
        ));
      }
    }
    _catalogFlat = next;
  }

  void _rebuildDisplay() {
    final byFolder = <String, List<VideoFile>>{};
    final order = <String>[];
    for (final folder in _catalog) {
      for (final v in folder.videos) {
        if (!_revealed.contains(v.remotePath)) continue;
        byFolder.putIfAbsent(folder.date, () {
          order.add(folder.date);
          return <VideoFile>[];
        }).add(v);
      }
    }
    _folders = [
      for (final d in order) VideoFolder(date: d, videos: byFolder[d]!),
    ];
    final flat = <_FlatItem>[];
    for (var fi = 0; fi < _folders.length; fi++) {
      final folder = _folders[fi];
      for (var vi = 0; vi < folder.videos.length; vi++) {
        flat.add(_FlatItem(
          folderIndex: fi,
          videoIndex: vi,
          date: folder.date,
          path: folder.videos[vi].remotePath,
        ));
      }
    }
    _flat = flat;
  }

  static bool _sameCatalogPaths(
    List<VideoFolder> a,
    List<VideoFolder> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].date != b[i].date) return false;
      if (a[i].videos.length != b[i].videos.length) return false;
      for (var j = 0; j < a[i].videos.length; j++) {
        if (a[i].videos[j].remotePath != b[i].videos[j].remotePath) {
          return false;
        }
      }
    }
    return true;
  }

  static List<VideoFolder> _mergePreserveEnrichment(
    List<VideoFolder> current,
    List<VideoFolder> next,
  ) {
    final byPath = <String, VideoFile>{};
    for (final folder in current) {
      for (final v in folder.videos) {
        byPath[v.remotePath] = v;
      }
    }
    if (byPath.isEmpty) return next;
    return [
      for (final folder in next)
        VideoFolder(
          date: folder.date,
          videos: [
            for (final v in folder.videos)
              if (byPath.containsKey(v.remotePath))
                _mergeVideo(byPath[v.remotePath]!, v)
              else
                v,
          ],
        ),
    ];
  }

  static VideoFile _mergeVideo(VideoFile enriched, VideoFile stub) {
    return stub.copyWith(
      thumbnailBase64: enriched.hasJpegThumbnail
          ? enriched.thumbnailBase64
          : stub.thumbnailBase64,
      duration: enriched.duration.inSeconds > 0
          ? enriched.duration
          : stub.duration,
      resolution: enriched.resolution != '—'
          ? enriched.resolution
          : stub.resolution,
      size: enriched.size > 0 ? enriched.size : stub.size,
      date: enriched.date.isNotEmpty ? enriched.date : stub.date,
    );
  }

  // --- Scroll → reveal window ----------------------------------------------

  void _onScroll() {
    _scrollDebounceTimer?.cancel();
    _scrollDebounceTimer = Timer(_scrollDebounce, () {
      if (!mounted || _exited) return;
      _scheduleWindowFromScroll();
    });
  }

  void _scheduleWindowFromScroll({bool immediate = false}) {
    if (!mounted || _exited || _catalogFlat.isEmpty) return;

    // Target how far ahead in the catalog we should reveal.
    final visibleEnd = _estimateVisibleRevealedEnd();
    final span = _firstScreenLimit;
    final prefetch = (span * _prefetchScreens).round().clamp(6, 40);
    var targetHi = _firstScreenDone
        ? (visibleEnd + prefetch).clamp(0, _catalogFlat.length)
        : _firstScreenLimit.clamp(0, _catalogFlat.length);

    // Keep pulling while first screen is short — extend past skips.
    if (!_firstScreenDone && _revealedCount < _firstScreenLimit) {
      final need = _firstScreenLimit - _revealedCount;
      // lower must be <= upper; short catalogs cannot use firstScreenLimit as floor.
      final floor = _firstScreenLimit > _catalogFlat.length
          ? _catalogFlat.length
          : _firstScreenLimit;
      targetHi = (_windowHi + need + _skipped.length)
          .clamp(floor, _catalogFlat.length);
    }

    final lo = 0;
    final hi = targetHi;
    if (lo == _windowLo && hi == _windowHi && !_thumbWorkerRunning) {
      final hasPending = _catalogFlat.take(hi).any(
            (e) =>
                e.path.isNotEmpty &&
                !_revealed.contains(e.path) &&
                !_skipped.contains(e.path) &&
                !_thumbInFlight.contains(e.path),
          );
      if (!hasPending) {
        if (!_firstScreenDone) {
          _finishFirstScreenIfStuck();
        }
        return;
      }
    }

    _windowLo = lo;
    _windowHi = hi;
    _rebuildThumbQueue();
    if (_thumbQueue.isEmpty) {
      if (!_firstScreenDone) {
        _finishFirstScreenIfStuck();
      }
      return;
    }
    unawaited(_runThumbWorker());
  }

  /// First-screen budget unmet but nothing left to try in the current catalog.
  void _finishFirstScreenIfStuck() {
    if (_firstScreenDone) return;
    final pending = _catalogFlat.any(
      (e) =>
          e.path.isNotEmpty &&
          !_revealed.contains(e.path) &&
          !_skipped.contains(e.path),
    );
    if (pending) return;
    _firstScreenDone = true;
    unawaited(_onFirstScreenComplete());
  }

  /// Approx how many catalog items correspond to the bottom of the viewport
  /// over the already-revealed list (plus a little slack).
  int _estimateVisibleRevealedEnd() {
    if (_flat.isEmpty) return _firstScreenLimit;
    final offset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    final viewH = _viewportHeight;
    final cell = _cellSize;
    if (cell < 8) return _revealedCount;

    var y = _listPadding;
    var flatIndex = 0;
    var last = 0;

    for (final folder in _folders) {
      y += _folderTitleHeight + _folderTitleGap;
      final n = folder.videos.length;
      final rows = (n + _gridCrossAxisCount - 1) ~/ _gridCrossAxisCount;
      for (var row = 0; row < rows; row++) {
        final rowTop = y + row * (cell + _gridSpacing);
        final rowBottom = rowTop + cell;
        final visible = rowBottom > offset && rowTop < offset + viewH;
        final rowEnd =
            (flatIndex + (row + 1) * _gridCrossAxisCount).clamp(0, flatIndex + n);
        if (visible) last = rowEnd;
      }
      y += rows * cell;
      if (rows > 1) y += (rows - 1) * _gridSpacing;
      y += _folderSectionBottom;
      flatIndex += n;
    }

    // Map revealed flat index → catalog progress (same order, minus skips).
    return (last + _skipped.length).clamp(0, _catalogFlat.length);
  }

  void _rebuildThumbQueue() {
    if (_catalogFlat.isEmpty) {
      _thumbQueue = const [];
      return;
    }

    // Catalog-order fill: visible/first-screen first, then prefetch below.
    // Priority stays newest-first because catalog is newest-first.
    final ordered = <String>[];
    final seen = <String>{};
    final limit = _windowHi.clamp(0, _catalogFlat.length);

    for (var i = 0; i < limit; i++) {
      final path = _catalogFlat[i].path;
      if (path.isEmpty) continue;
      if (_revealed.contains(path) || _skipped.contains(path)) continue;
      if (_thumbInFlight.contains(path)) continue;
      if (seen.add(path)) ordered.add(path);
    }

    // Extra below-window prefetch after first screen.
    if (_firstScreenDone) {
      for (var i = limit; i < _catalogFlat.length && i < limit + 24; i++) {
        final path = _catalogFlat[i].path;
        if (path.isEmpty) continue;
        if (_revealed.contains(path) || _skipped.contains(path)) continue;
        if (_thumbInFlight.contains(path)) continue;
        if (seen.add(path)) ordered.add(path);
      }
    }

    _thumbQueue = ordered;
    // ignore: avoid_print
    print(
      'Playback reveal window [0,$_windowHi) queue=${_thumbQueue.length} '
      'revealed=$_revealedCount',
    );
  }

  Future<void> _runThumbWorker() async {
    if (_thumbWorkerRunning) return;
    _thumbWorkerRunning = true;
    final gen = _thumbGen;
    try {
      while (mounted && !_exited && gen == _thumbGen) {
        if (_thumbQueue.isEmpty) break;
        final path = _thumbQueue.first;
        _thumbQueue = _thumbQueue.sublist(1);

        final catalogIdx = _catalogIndexOf(path);
        if (catalogIdx < 0) continue;
        if (_revealed.contains(path) || _skipped.contains(path)) continue;

        // Cancel if far past current reveal window (fast fling rebuilds queue).
        if (catalogIdx >= _windowHi + 40) continue;

        if (_thumbInFlight.contains(path)) continue;
        _thumbInFlight.add(path);

        VideoCellMedia? media;
        try {
          media = await AppDependencies.camera.getVideoCellMedia(path);
        } finally {
          _thumbInFlight.remove(path);
        }
        if (!mounted || _exited || gen != _thumbGen) return;

        if (media == null) {
          _skipped.add(path);
          // ignore: avoid_print
          print('Playback skip unreadable/failed $path');
          // Keep pulling so first screen still fills with readable files.
          if (!_firstScreenDone) {
            _windowHi =
                (_windowHi + 1).clamp(0, _catalogFlat.length);
            _rebuildThumbQueue();
          }
          continue;
        }

        // Discard if scrolled/window moved far away before apply (prefetch ok).
        final nowIdx = _catalogIndexOf(path);
        if (nowIdx < 0 || nowIdx >= _windowHi + 40) continue;

        _applyCellMedia(path, media);
      }
    } finally {
      _thumbWorkerRunning = false;
      if (mounted && !_exited && gen == _thumbGen) {
        if (_thumbQueue.isNotEmpty) {
          unawaited(_runThumbWorker());
        } else if (!_firstScreenDone) {
          if (_revealedCount >= _firstScreenLimit) {
            _firstScreenDone = true;
            unawaited(_onFirstScreenComplete());
          } else {
            _finishFirstScreenIfStuck();
            if (!_firstScreenDone && _windowHi < _catalogFlat.length) {
              _windowHi =
                  (_windowHi + 3).clamp(0, _catalogFlat.length);
              _rebuildThumbQueue();
              if (_thumbQueue.isNotEmpty) {
                unawaited(_runThumbWorker());
              }
            }
          }
        } else if (_loadingMore &&
            _thumbQueue.isEmpty &&
            _thumbInFlight.isEmpty) {
          setState(() => _loadingMore = false);
        }
      }
    }
  }

  int _catalogIndexOf(String path) {
    for (var i = 0; i < _catalogFlat.length; i++) {
      if (_catalogFlat[i].path == path) return i;
    }
    return -1;
  }

  void _applyCellMedia(String path, VideoCellMedia media) {
    Uint8List? bytes;
    try {
      bytes = base64Decode(media.thumbnailBase64);
      PlaybackMemoryCache.putThumb(path, bytes);
    } catch (_) {}

    final nextCatalog = List<VideoFolder>.from(_catalog);
    var updated = false;
    for (var fi = 0; fi < nextCatalog.length; fi++) {
      final videos = nextCatalog[fi].videos;
      final vIdx = videos.indexWhere((v) => v.remotePath == path);
      if (vIdx < 0) continue;
      final latest = List<VideoFile>.from(videos);
      latest[vIdx] = latest[vIdx].copyWith(
        thumbnailBase64: media.thumbnailBase64,
        duration: Duration(seconds: media.durationSec),
        resolution: media.resolution,
        size: media.size,
        date: media.date,
      );
      nextCatalog[fi] =
          VideoFolder(date: nextCatalog[fi].date, videos: latest);
      updated = true;
      break;
    }
    if (!updated) return;

    _catalog = nextCatalog;
    _rebuildCatalogFlat();
    _revealed.add(path);
    _rebuildDisplay();

    if (!_firstScreenDone && _revealedCount >= _firstScreenLimit) {
      _firstScreenDone = true;
      unawaited(_onFirstScreenComplete());
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _loadingMore = !_firstScreenDone ||
          _thumbQueue.isNotEmpty ||
          _thumbInFlight.isNotEmpty;
    });
    PlaybackMemoryCache.save(_folders);

    // Only extend the window when there is still work in catalog.
    if (_thumbQueue.isEmpty) {
      final hasPending = _catalogFlat.any(
        (e) =>
            e.path.isNotEmpty &&
            !_revealed.contains(e.path) &&
            !_skipped.contains(e.path),
      );
      if (hasPending) {
        _scheduleWindowFromScroll(immediate: true);
      }
    }
  }

  Future<void> _handleBack() async {
    if (_selectMode) {
      setState(() {
        _selectMode = false;
        _selectedPaths.clear();
      });
      return;
    }
    if (_exited) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    _exited = true;
    _thumbGen++;
    try {
      if (_playbackEntered) {
        final state = await AppDependencies.camera.exitPlayback();
        AppDependencies.cameraModeManager.applyWireState(
          state ?? 'prerecording',
        );
      } else {
        // Enter may still be in flight — force prerecording before Home.
        await AppDependencies.cameraModeManager.ensurePrerecording();
      }
    } catch (error) {
      // ignore: avoid_print
      print('Playback exit / ensurePrerecording: $error');
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _toggleSelectMode() {
    setState(() {
      _selectMode = !_selectMode;
      if (!_selectMode) _selectedPaths.clear();
    });
  }

  void _toggleVideoSelection(String path) {
    if (path.isEmpty) return;
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
      } else {
        _selectedPaths.add(path);
      }
    });
  }

  List<String> _pathsInFolder(VideoFolder folder) => [
        for (final v in folder.videos)
          if (v.remotePath.isNotEmpty) v.remotePath,
      ];

  bool? _folderSelectValue(VideoFolder folder) {
    final paths = _pathsInFolder(folder);
    if (paths.isEmpty) return false;
    final selected = paths.where(_selectedPaths.contains).length;
    if (selected == 0) return false;
    if (selected == paths.length) return true;
    return null; // partial
  }

  void _toggleFolderSelection(VideoFolder folder) {
    final paths = _pathsInFolder(folder);
    if (paths.isEmpty) return;
    final allSelected = paths.every(_selectedPaths.contains);
    setState(() {
      if (allSelected) {
        _selectedPaths.removeAll(paths);
      } else {
        _selectedPaths.addAll(paths);
      }
    });
  }

  Future<void> _onBulkDownload() async {
    if (!_hasSelection) return;
    final save = await showSaveToPhotosSheet(context);
    if (!mounted || !save) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Save to Photos — coming soon'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _onBulkDelete() async {
    if (!_hasSelection) return;
    final paths = _selectedPaths.toList();
    final confirmed = await confirmPlaybackDelete(
      context,
      count: paths.length,
    );
    if (!mounted || !confirmed) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return const PopScope(
          canPop: false,
          child: Center(
            child: Card(
              color: AppColors.surfaceElevated,
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppColors.accent),
                    SizedBox(height: 16),
                    Text(
                      'Deleting…',
                      style: TextStyle(color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    String? error;
    try {
      // Whole date folders → msg_id 2056; remaining files → msg_id 1281.
      final filesLeft = paths.toSet();
      for (final folder in _catalog) {
        final folderPaths = _pathsInFolder(folder);
        if (folderPaths.isEmpty) continue;
        if (!folderPaths.every(filesLeft.contains)) continue;
        final folderPath = _folderPathFromFile(folderPaths.first);
        if (folderPath == null) continue;
        await AppDependencies.camera.deleteFolder(folderPath);
        for (final path in folderPaths) {
          PlaybackMemoryCache.removeVideo(path);
          _selectedPaths.remove(path);
          filesLeft.remove(path);
        }
      }
      for (final path in filesLeft) {
        await AppDependencies.camera.deleteVideo(path);
        PlaybackMemoryCache.removeVideo(path);
        _selectedPaths.remove(path);
      }
    } catch (e) {
      error = e.toString();
    }

    if (!mounted) return;
    Navigator.of(context).pop(); // progress
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Delete failed: $error'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    setState(() {
      _selectMode = false;
      _selectedPaths.clear();
    });
    await _afterVideoDeleted();
  }

  Future<void> _onVideoTap(VideoFile video) async {
    if (video.remotePath.isEmpty) return;

    if (_selectMode) {
      _toggleVideoSelection(video.remotePath);
      return;
    }

    // Guard against double Semantics/pointer activations stacking Download routes.
    if (_openingVideo) return;
    _openingVideo = true;
    try {
      Object? playerResult;
      final cachedUrl = PlaybackMemoryCache.playUrlFor(video.remotePath);
      if (cachedUrl != null && cachedUrl.isNotEmpty) {
        playerResult = await Navigator.pushNamed(
          context,
          AppRoutes.player,
          arguments: PlaybackPlayArgs(video: video, playUrl: cachedUrl),
        );
      } else {
        // Download page pushReplacement → player; Future completes when player pops.
        playerResult = await Navigator.pushNamed(
          context,
          AppRoutes.download,
          arguments: video,
        );
      }
      if (!mounted) return;
      if (playerResult == true) {
        await _afterVideoDeleted();
      } else {
        setState(() {}); // refresh downloaded badges after return
      }
    } finally {
      _openingVideo = false;
    }
  }

  /// Sync list UI after a successful delete from the player.
  Future<void> _afterVideoDeleted() async {
    final cached = PlaybackMemoryCache.folders;
    if (cached == null || cached.isEmpty) {
      _catalog = const [];
      _folders = const [];
      _catalogFlat = const [];
      _flat = const [];
      _revealed.clear();
      _skipped.clear();
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
          _error = null;
        });
      }
      unawaited(_refreshIndexQuietly());
      return;
    }

    _catalog = _sortCatalogFolders(cached);
    _rebuildCatalogFlat();
    _revealed.removeWhere(
      (path) => !_catalogFlat.any((e) => e.path == path),
    );
    _skipped.removeWhere(
      (path) => !_catalogFlat.any((e) => e.path == path),
    );
    _rebuildDisplay();
    if (mounted) {
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    }
    _scheduleWindowFromScroll(immediate: true);
    unawaited(_refreshIndexQuietly());
  }

  @override
  Widget build(BuildContext context) {
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (isCurrent && LayoutOrientation.isLandscapeOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          LayoutOrientation.ensurePortrait(context);
        }
      });
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Semantics(
        container: true,
        label: 'Video Playback page',
        child: Scaffold(
        key: AppKeys.playbackPage,
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Text('Video Playback'),
              if (!_loading && _error == null && _videoCount > 0)
                Text(
                  _selectMode && _hasSelection
                      ? '${_selectedPaths.length} selected'
                      : (!_firstScreenDone && _revealedCount < _videoCount)
                          ? '$_revealedCount / $_videoCount videos'
                          : '$_videoCount videos',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                  ),
                ),
            ],
          ),
          centerTitle: true,
          leading: IconButton(
            key: AppKeys.playbackBack,
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => _handleBack(),
          ),
          actions: [
            if (!_loading && _error == null && _folders.isNotEmpty)
              IconButton(
                key: AppKeys.playbackSelect,
                tooltip: _selectMode ? 'Cancel selection' : 'Select',
                onPressed: _toggleSelectMode,
                icon: Icon(
                  Icons.checklist_rtl,
                  color: _selectMode
                      ? AppColors.accent
                      : AppColors.textSecondary,
                ),
              ),
          ],
        ),
        body: Stack(
          children: [
            LayoutBuilder(
          builder: (context, constraints) {
            _scheduleLoadIfNeeded(constraints);
            if (_loading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (_error != null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () {
                          _loadScheduled = false;
                          _scheduleLoadIfNeeded(constraints);
                        },
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (_folders.isEmpty) {
              return Center(
                child: Semantics(
                  label: 'No videos',
                  child: const Text(
                    'No videos',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              );
            }
            return Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              trackVisibility: true,
              thickness: 6,
              radius: const Radius.circular(3),
              child: CustomScrollView(
                controller: _scrollController,
                primary: false,
                slivers: [
                  const SliverPadding(
                    padding: EdgeInsets.only(top: _listPadding),
                  ),
                  for (var fi = 0; fi < _folders.length; fi++) ...[
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _listPadding,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(
                            bottom: _folderTitleGap,
                          ),
                          child: SizedBox(
                            height: 28,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _folders[fi].date,
                                    style: const TextStyle(
                                      color: AppColors.textPrimary,
                                      fontSize: _folderTitleHeight,
                                      fontWeight: FontWeight.w700,
                                      height: 1,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${_folderTotalCount(_folders[fi].date)} videos',
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    height: 1,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                // Always reserve slot so toggle does not shift titles.
                                SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: _selectMode
                                      ? Semantics(
                                          button: true,
                                          label:
                                              'select folder ${_folders[fi].date}',
                                          checked: _folderSelectValue(
                                                _folders[fi],
                                              ) ==
                                              true,
                                          onTap: () => _toggleFolderSelection(
                                            _folders[fi],
                                          ),
                                          child: ExcludeSemantics(
                                            child: Checkbox(
                                              tristate: true,
                                              value: _folderSelectValue(
                                                _folders[fi],
                                              ),
                                              onChanged: (_) =>
                                                  _toggleFolderSelection(
                                                _folders[fi],
                                              ),
                                              activeColor: AppColors.accent,
                                              side: const BorderSide(
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        )
                                      : null,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _listPadding,
                      ),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _gridCrossAxisCount,
                          mainAxisSpacing: _gridSpacing,
                          crossAxisSpacing: _gridSpacing,
                          childAspectRatio: 1,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, videoIndex) {
                            final video = _folders[fi].videos[videoIndex];
                            final path = video.remotePath;
                            return VideoThumbnail(
                              key: ValueKey(path),
                              video: video,
                              selectionMode: _selectMode,
                              selected: _selectedPaths.contains(path),
                              onTap: () => _onVideoTap(video),
                            );
                          },
                          childCount: _folders[fi].videos.length,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(height: _folderSectionBottom),
                    ),
                  ],
                  if (_loadingMore)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
                    ),
                  const SliverPadding(
                    padding: EdgeInsets.only(bottom: _listPadding),
                  ),
                ],
              ),
            );
              },
            ),
            if (_selectMode)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _buildSelectBottomBar(),
              ),
          ],
        ),
        ),
      ),
    );
  }

  /// Parent date folder for a video path (no trailing `/` — msg_id 2056).
  /// e.g. `/tmp/SD0/VIDEOS/01-01-2026/SHOT0001.MP4` → `/tmp/SD0/VIDEOS/01-01-2026`
  static String? _folderPathFromFile(String filePath) {
    final path = filePath.trim();
    final i = path.lastIndexOf('/');
    if (i <= 0) return null;
    final dir = path.substring(0, i);
    if (dir.isEmpty) return null;
    return dir.endsWith('/') ? dir.substring(0, dir.length - 1) : dir;
  }

  Widget _buildSelectBottomBar() {
    final active = _hasSelection;
    final color = active ? AppColors.textPrimary : AppColors.textSecondary;
    return Material(
      color: AppColors.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 56,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                key: AppKeys.playbackDownloadAction,
                tooltip: 'Download',
                onPressed: active ? () => unawaited(_onBulkDownload()) : null,
                icon: Icon(Icons.download_outlined, color: color, size: 28),
              ),
              IconButton(
                key: AppKeys.playbackDeleteAction,
                tooltip: 'Delete',
                onPressed: active ? () => unawaited(_onBulkDelete()) : null,
                icon: Icon(
                  Icons.delete_outline,
                  color: active ? AppColors.record : AppColors.textSecondary,
                  size: 28,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlatItem {
  const _FlatItem({
    required this.folderIndex,
    required this.videoIndex,
    required this.date,
    required this.path,
  });

  final int folderIndex;
  final int videoIndex;
  final String date;
  final String path;
}

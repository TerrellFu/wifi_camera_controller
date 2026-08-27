import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

/// Benchmarks Camera-X1 Playback hot path (no extra pub deps):
///   1) file info (msg_id 1026)
///   2) thumbnail JPEG (msg_id 1025 + :8787)
///   3) base64 encode (Bridge → Flutter JSON path)
///
/// Writes JPEGs under [bench_out/] for a follow-up Flutter decode bench.
///
/// Usage (stop Camera Bridge first — exclusive TCP :7878):
///   cd tools/camera_bridge
///   dart run bin/bench_playback.dart
///   dart run bin/bench_playback.dart --count 12
Future<void> main(List<String> args) async {
  var count = 10;
  var rounds = 1;
  var doEnter = true;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--count' && i + 1 < args.length) {
      count = int.tryParse(args[i + 1]) ?? count;
    }
    if (args[i] == '--rounds' && i + 1 < args.length) {
      rounds = int.tryParse(args[i + 1]) ?? rounds;
    }
    if (args[i] == '--no-enter') {
      doEnter = false;
    }
  }
  if (rounds < 1) rounds = 1;

  final outDir = Directory('bench_out');
  if (outDir.existsSync()) {
    outDir.deleteSync(recursive: true);
  }
  outDir.createSync();

  final tcp = CameraTcpClient();
  stdout.writeln('=== Playback timing bench (TCP) ===');
  stdout.writeln('Camera ${BridgeConfig.commandIp}:${BridgeConfig.commandPort}');
  stdout.writeln('Target samples/round: $count  rounds: $rounds');
  stdout.writeln('FolderList_Enter: ${doEnter ? "yes (+1s settle)" : "NO (--no-enter)"}');
  stdout.writeln('JPEG out: ${outDir.absolute.path}');
  stdout.writeln('');

  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  await tcp.startSession();
  if (doEnter) {
    await tcp.sendFolderList('FolderList_Enter');
    stdout.writeln('FolderList_Enter ok — settle 1s before LS/info/thumb…');
    await Future<void>.delayed(const Duration(seconds: 1));
  } else {
    stdout.writeln('Skipping FolderList_Enter — LS/info/thumb immediately…');
  }

  final listed = await _listNewest(tcp, probe: math.max(count * 3, 48));
  stdout.writeln('LS candidates: ${listed.length}');

  final samples = <_Sample>[];
  final manifest = <Map<String, Object>>[];
  var thumbSpikes = 0;
  var infoSpikes = 0;

  for (var round = 1; round <= rounds; round++) {
    stdout.writeln('');
    stdout.writeln('--- round $round/$rounds ---');
    var gotThisRound = 0;
    for (final item in listed) {
      if (gotThisRound >= count) break;

      final infoSw = Stopwatch()..start();
      final info = await tcp.sendFileInfo(item.path);
      infoSw.stop();
      final infoMs = infoSw.elapsedMicroseconds / 1000.0;
      if (!_rvalOk(info)) {
        stdout.writeln(
          'skip info-fail ${item.name} '
          'rval=${info['rval'] ?? info['Rval']} '
          '(${infoMs.toStringAsFixed(0)}ms)',
        );
        continue;
      }

      final thumbSw = Stopwatch()..start();
      final jpeg = await tcp.sendGetThumb(item.path);
      thumbSw.stop();
      final thumbMs = thumbSw.elapsedMicroseconds / 1000.0;
      if (jpeg == null ||
          jpeg.length < 4 ||
          jpeg[0] != 0xff ||
          jpeg[1] != 0xd8) {
        stdout.writeln(
          'skip thumb-fail ${item.name} (${thumbMs.toStringAsFixed(0)}ms)',
        );
        continue;
      }

      final b64Sw = Stopwatch()..start();
      final b64Len = base64Encode(jpeg).length;
      b64Sw.stop();
      final b64Ms = b64Sw.elapsedMicroseconds / 1000.0;

      gotThisRound++;
      if (infoMs >= 100) infoSpikes++;
      if (thumbMs >= 100) thumbSpikes++;

      // Only keep first-round JPEGs on disk (enough for decode bench).
      final fileName =
          '${samples.length.toString().padLeft(3, '0')}_${item.name}.jpg';
      if (round == 1) {
        final file = File('${outDir.path}${Platform.pathSeparator}$fileName');
        await file.writeAsBytes(jpeg, flush: true);
      }

      final sample = _Sample(
        name: item.name,
        path: item.path,
        jpegBytes: jpeg.length,
        infoMs: infoMs,
        thumbMs: thumbMs,
        b64Ms: b64Ms,
        fileName: fileName,
        round: round,
      );
      samples.add(sample);
      manifest.add({
        'round': round,
        'name': sample.name,
        'path': sample.path,
        'file': fileName,
        'jpeg_bytes': sample.jpegBytes,
        'b64_chars': b64Len,
        'info_ms': sample.infoMs,
        'thumb_ms': sample.thumbMs,
        'b64_ms': sample.b64Ms,
      });

      final mark = StringBuffer();
      if (infoMs >= 100) mark.write(' INFO_SPIKE');
      if (thumbMs >= 100) mark.write(' THUMB_SPIKE');
      stdout.writeln(
        '${samples.length.toString().padLeft(3)}. r$round '
        '${item.name.padRight(12)} '
        'info=${_ms(infoMs)}  '
        'thumb=${_ms(thumbMs)}  '
        'b64=${_ms(b64Ms)}  '
        'jpeg=${jpeg.length}B$mark',
      );
    }
  }

  if (doEnter) {
    try {
      await tcp.sendFolderList('FolderList_Exit');
    } catch (_) {}
  }
  await tcp.disconnect(sendStopSession: true);

  if (samples.isEmpty) {
    stderr.writeln('No readable samples — is the camera AP connected?');
    exitCode = 2;
    return;
  }

  await File('${outDir.path}${Platform.pathSeparator}manifest.json')
      .writeAsString(const JsonEncoder.withIndent('  ').convert({
    'rounds': rounds,
    'count_per_round': count,
    'do_enter': doEnter,
    'samples': manifest,
    'spikes': {
      'info_ge_100ms': infoSpikes,
      'thumb_ge_100ms': thumbSpikes,
      'n': samples.length,
      'info_rate': samples.isEmpty ? 0 : infoSpikes / samples.length,
      'thumb_rate': samples.isEmpty ? 0 : thumbSpikes / samples.length,
    },
    'summary': {
      'n': samples.length,
      'info_ms': _statMap(samples.map((s) => s.infoMs)),
      'thumb_ms': _statMap(samples.map((s) => s.thumbMs)),
      'b64_ms': _statMap(samples.map((s) => s.b64Ms)),
    },
  }));

  stdout.writeln('');
  stdout.writeln('=== Summary (n=${samples.length}, rounds=$rounds) ===');
  _printStat('file info (1026)', samples.map((s) => s.infoMs));
  _printStat('thumb fetch (1025)', samples.map((s) => s.thumbMs));
  _printStat('base64 encode', samples.map((s) => s.b64Ms));

  final perVideo =
      samples.map((s) => s.infoMs + s.thumbMs + s.b64Ms).toList();
  _printStat('sum per video (info+thumb+b64)', perVideo);

  final jpegSizes = samples.map((s) => s.jpegBytes.toDouble()).toList();
  stdout.writeln(
    'JPEG size: avg=${_avg(jpegSizes).toStringAsFixed(0)}B  '
    'min=${jpegSizes.reduce(math.min).toStringAsFixed(0)}B  '
    'max=${jpegSizes.reduce(math.max).toStringAsFixed(0)}B',
  );

  stdout.writeln('');
  stdout.writeln(
    'Spikes (>=100ms): info=$infoSpikes/${samples.length} '
    '(${(100.0 * infoSpikes / samples.length).toStringAsFixed(1)}%)  '
    'thumb=$thumbSpikes/${samples.length} '
    '(${(100.0 * thumbSpikes / samples.length).toStringAsFixed(1)}%)',
  );
  for (final s in samples.where((e) => e.infoMs >= 100 || e.thumbMs >= 100)) {
    stdout.writeln(
      '  spike r${s.round} ${s.name} '
      'info=${s.infoMs.toStringAsFixed(1)}ms '
      'thumb=${s.thumbMs.toStringAsFixed(1)}ms',
    );
  }
}

class _Sample {
  _Sample({
    required this.name,
    required this.path,
    required this.jpegBytes,
    required this.infoMs,
    required this.thumbMs,
    required this.b64Ms,
    required this.fileName,
    required this.round,
  });

  final String name;
  final String path;
  final int jpegBytes;
  final double infoMs;
  final double thumbMs;
  final double b64Ms;
  final String fileName;
  final int round;
}

class _Listed {
  _Listed(this.path, this.name, this.stamp);
  final String path;
  final String name;
  final DateTime stamp;
}

Future<List<_Listed>> _listNewest(
  CameraTcpClient tcp, {
  required int probe,
}) async {
  final root = await tcp.sendLs(BridgeConfig.videosRoot);
  if (!_rvalOk(root)) {
    throw StateError('LS root failed: $root');
  }

  final folders = _parseListing(root['listing'])
    ..sort((a, b) => b.stamp.compareTo(a.stamp));

  final out = <_Listed>[];
  for (final folder in folders) {
    if (out.length >= probe) break;
    final key = folder.name.endsWith('/') ? folder.name : '${folder.name}/';
    final folderPath = '${BridgeConfig.videosRoot}$key';
    final filesResp = await tcp.sendLs('$folderPath -D -S');
    if (!_rvalOk(filesResp)) continue;
    final files = _parseListing(filesResp['listing'])
        .where((e) => e.name.toUpperCase().endsWith('.MP4'))
        .toList()
      ..sort((a, b) => b.stamp.compareTo(a.stamp));
    for (final f in files) {
      out.add(_Listed('$folderPath${f.name}', f.name, f.stamp));
      if (out.length >= probe) break;
    }
  }
  out.sort((a, b) => b.stamp.compareTo(a.stamp));
  return out;
}

class _Entry {
  _Entry(this.name, this.meta, this.stamp);
  final String name;
  final String meta;
  final DateTime stamp;
}

List<_Entry> _parseListing(Object? raw) {
  if (raw is! List) return const [];
  final out = <_Entry>[];
  for (final item in raw) {
    if (item is! Map) continue;
    if (item.isEmpty) continue;
    final name = item.keys.first.toString();
    final meta = '${item.values.first}';
    out.add(_Entry(name, meta, _stampFromMeta(meta)));
  }
  return out;
}

DateTime _stampFromMeta(String meta) {
  final parts = meta.split('|');
  if (parts.length < 2) return DateTime.fromMillisecondsSinceEpoch(0);
  return DateTime.tryParse(parts.last.trim().replaceFirst(' ', 'T')) ??
      DateTime.fromMillisecondsSinceEpoch(0);
}

bool _rvalOk(Map<String, dynamic> response) {
  final rval = response['rval'] ?? response['Rval'];
  if (rval == null) return true;
  if (rval is int) return rval == 0;
  return '$rval' == '0';
}

String _ms(double ms) => '${ms.toStringAsFixed(1)}ms';

void _printStat(String label, Iterable<double> values) {
  final list = values.toList()..sort();
  if (list.isEmpty) return;
  stdout.writeln(
    '${label.padRight(40)} '
    'avg=${_avg(list).toStringAsFixed(1)}ms  '
    'p50=${_percentile(list, 0.50).toStringAsFixed(1)}ms  '
    'p95=${_percentile(list, 0.95).toStringAsFixed(1)}ms  '
    'min=${list.first.toStringAsFixed(1)}ms  '
    'max=${list.last.toStringAsFixed(1)}ms',
  );
}

Map<String, double> _statMap(Iterable<double> values) {
  final list = values.toList()..sort();
  return {
    'avg': _avg(list),
    'p50': _percentile(list, 0.50),
    'p95': _percentile(list, 0.95),
    'min': list.first,
    'max': list.last,
  };
}

double _avg(List<double> list) =>
    list.fold<double>(0, (a, b) => a + b) / list.length;

double _percentile(List<double> sorted, double p) {
  if (sorted.isEmpty) return 0;
  if (sorted.length == 1) return sorted.first;
  final idx = (p * (sorted.length - 1)).clamp(0, sorted.length - 1);
  final lo = idx.floor();
  final hi = idx.ceil();
  if (lo == hi) return sorted[lo];
  final t = idx - lo;
  return sorted[lo] * (1 - t) + sorted[hi] * t;
}

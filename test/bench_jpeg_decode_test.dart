import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// Decodes JPEGs produced by `tools/camera_bridge/bin/bench_playback.dart`
/// using the same codec path as Flutter `Image.memory`.
///
/// Run after the TCP bench:
///   flutter test test/bench_jpeg_decode_test.dart
void main() {
  test('JPEG decode + getNextFrame timing', () async {
    final dir = Directory('tools/camera_bridge/bench_out');
    expect(
      dir.existsSync(),
      isTrue,
      reason: 'Run: dart run bin/bench_playback.dart in tools/camera_bridge first',
    );

    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jpg'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    expect(files, isNotEmpty);

    final decodeMs = <double>[];
    final frameMs = <double>[];
    final totalMs = <double>[];
    final sizes = <int>[];

    for (final file in files) {
      final bytes = await file.readAsBytes();
      sizes.add(bytes.length);

      final swDecode = Stopwatch()..start();
      final codec = await ui.instantiateImageCodec(bytes);
      swDecode.stop();

      final swFrame = Stopwatch()..start();
      final frame = await codec.getNextFrame();
      swFrame.stop();
      frame.image.dispose();

      decodeMs.add(swDecode.elapsedMicroseconds / 1000.0);
      frameMs.add(swFrame.elapsedMicroseconds / 1000.0);
      totalMs.add(
        (swDecode.elapsedMicroseconds + swFrame.elapsedMicroseconds) / 1000.0,
      );

      // ignore: avoid_print
      print(
        '${file.uri.pathSegments.last.padRight(28)} '
        'bytes=${bytes.length}  '
        'codec=${decodeMs.last.toStringAsFixed(2)}ms  '
        'frame=${frameMs.last.toStringAsFixed(2)}ms  '
        'total=${totalMs.last.toStringAsFixed(2)}ms',
      );
    }

    // ignore: avoid_print
    print('');
    // ignore: avoid_print
    print('=== Flutter JPEG decode summary (n=${files.length}) ===');
    _printStat('instantiateImageCodec', decodeMs);
    _printStat('getNextFrame', frameMs);
    _printStat('codec+frame (display-ready)', totalMs);
    // ignore: avoid_print
    print(
      'JPEG size: avg=${_avg(sizes.map((e) => e.toDouble()).toList()).toStringAsFixed(0)}B  '
      'min=${sizes.reduce(math.min)}B  max=${sizes.reduce(math.max)}B',
    );

    final manifestFile = File('${dir.path}/manifest.json');
    if (manifestFile.existsSync()) {
      final manifest =
          jsonDecode(await manifestFile.readAsString()) as Map<String, dynamic>;
      final combined = <Map<String, Object?>>[];
      final samples = (manifest['samples'] as List).cast<Map<String, dynamic>>();
      for (var i = 0; i < samples.length && i < totalMs.length; i++) {
        combined.add({
          ...samples[i],
          'flutter_codec_ms': decodeMs[i],
          'flutter_frame_ms': frameMs[i],
          'flutter_decode_total_ms': totalMs[i],
        });
      }
      final out = File('${dir.path}/timings_full.json');
      await out.writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'samples': combined,
          'flutter_decode_summary': {
            'codec_ms': _statMap(decodeMs),
            'frame_ms': _statMap(frameMs),
            'total_ms': _statMap(totalMs),
          },
        }),
      );
      // ignore: avoid_print
      print('Wrote ${out.path}');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}

void _printStat(String label, List<double> values) {
  final list = List<double>.from(values)..sort();
  // ignore: avoid_print
  print(
    '${label.padRight(32)} '
    'avg=${_avg(list).toStringAsFixed(2)}ms  '
    'p50=${_percentile(list, 0.50).toStringAsFixed(2)}ms  '
    'p95=${_percentile(list, 0.95).toStringAsFixed(2)}ms  '
    'min=${list.first.toStringAsFixed(2)}ms  '
    'max=${list.last.toStringAsFixed(2)}ms',
  );
}

Map<String, double> _statMap(List<double> values) {
  final list = List<double>.from(values)..sort();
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
  if (sorted.length == 1) return sorted.first;
  final idx = (p * (sorted.length - 1)).clamp(0, sorted.length - 1);
  final lo = idx.floor();
  final hi = idx.ceil();
  if (lo == hi) return sorted[lo];
  final t = idx - lo;
  return sorted[lo] * (1 - t) + sorted[hi] * t;
}

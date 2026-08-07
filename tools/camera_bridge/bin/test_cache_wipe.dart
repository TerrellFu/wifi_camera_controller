import 'dart:io';

import 'package:camera_bridge/playback_download_service.dart';

/// Stress-test playback download cache wipe (disconnect cleanup).
Future<void> main() async {
  final dir = PlaybackDownloadService.cacheDirectory();
  stdout.writeln('Cache dir: ${dir.path}');

  var failures = 0;
  for (var round = 1; round <= 6; round++) {
    stdout.writeln('\n=== Round $round ===');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }

    // Seed completed files.
    final files = <File>[];
    for (var i = 0; i < 4; i++) {
      final f = File('${dir.path}${Platform.pathSeparator}round${round}_$i.MP4');
      f.writeAsBytesSync(List<int>.filled(64 * 1024, i));
      files.add(f);
    }

    // Hold one file open (simulates in-flight IOSink / media read on Windows).
    final locked = files.first;
    final sink = locked.openWrite(mode: FileMode.append);
    sink.add([1, 2, 3, 4]);
    await sink.flush();

    // First wipe while locked — may leave the open file.
    var left = await PlaybackDownloadService.wipeCacheDirectory(
      extraPaths: files.map((f) => f.path).toList(),
    );
    stdout.writeln('While locked, remaining=${left.length}');

    // Release lock then wipe again (disconnect path closes sinks first).
    await sink.close();
    left = await PlaybackDownloadService.wipeCacheDirectory(
      extraPaths: files.map((f) => f.path).toList(),
    );

    final still = dir.existsSync() ? dir.listSync() : <FileSystemEntity>[];
    if (left.isNotEmpty || still.isNotEmpty) {
      failures++;
      stdout.writeln('FAIL remaining=${left.length} dirEntries=${still.length}');
      for (final e in still) {
        stdout.writeln('  left: ${e.path}');
      }
    } else {
      stdout.writeln('PASS cache empty');
    }
  }

  // Also wipe any pre-existing leftovers once more.
  final leftover = await PlaybackDownloadService.wipeCacheDirectory();
  stdout.writeln('\nFinal leftover wipe: ${leftover.length}');
  for (final p in leftover) {
    stdout.writeln('  $p');
  }

  if (failures > 0 || leftover.isNotEmpty) {
    stderr.writeln('\nRESULT: FAIL ($failures rounds, ${leftover.length} leftover)');
    exit(1);
  }
  stdout.writeln('\nRESULT: PASS (6/6 rounds)');
}

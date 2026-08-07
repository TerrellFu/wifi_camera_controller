import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';
import 'package:camera_bridge/thumbnail_server.dart';

/// Probe one Playback thumb end-to-end.
///
/// Usage (from tools/camera_bridge, camera AP connected):
///   dart run bin/probe_thumb.dart
///   dart run bin/probe_thumb.dart /tmp/SD0/VIDEOS/08-04-2026/SHOT0001.MP4
Future<void> main(List<String> args) async {
  final client = CameraTcpClient();
  final thumbs = ThumbnailServer();

  stdout.writeln('Connecting ${BridgeConfig.commandIp}:${BridgeConfig.commandPort}…');
  await client.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await client.startSession();
  stdout.writeln('token=$token');

  await thumbs.start();
  stdout.writeln('Thumb server :${BridgeConfig.thumbnailPort}');

  // Enter folder mode + list one file if path not given.
  String path;
  if (args.isNotEmpty) {
    path = args.first;
  } else {
    stdout.writeln('FolderList_Enter…');
    final enter = await client.sendFolderList('FolderList_Enter');
    stdout.writeln('enter=$enter');
    await Future<void>.delayed(const Duration(milliseconds: 500));

    final root = await client.sendLs(BridgeConfig.videosRoot);
    stdout.writeln('folders rval=${root['rval']} listing=${root['listing']}');
    final listing = root['listing'];
    if (listing is! List || listing.isEmpty) {
      stderr.writeln('No folders');
      exit(2);
    }
    final first = listing.first as Map;
    final folderKey = first.keys.first.toString();
    final folderPath =
        '${BridgeConfig.videosRoot}${folderKey.endsWith('/') ? folderKey : '$folderKey/'}';
    final files = await client.sendLs('$folderPath -D -S');
    stdout.writeln('files rval=${files['rval']} listing=${files['listing']}');
    final fileListing = files['listing'];
    if (fileListing is! List || fileListing.isEmpty) {
      stderr.writeln('No files');
      exit(3);
    }
    String? fileName;
    for (final item in fileListing) {
      if (item is! Map) continue;
      final name = item.keys.first.toString();
      if (name.toLowerCase().endsWith('.mp4')) {
        fileName = name;
        break;
      }
    }
    if (fileName == null) {
      stderr.writeln('No mp4 in folder');
      exit(4);
    }
    path = '$folderPath$fileName';
  }

  stdout.writeln('Thumb path=$path');
  final clientFuture = thumbs.waitForClient(timeout: const Duration(seconds: 8));
  stdout.writeln('Armed :8787 waiter, sending 1025…');
  final sw = Stopwatch()..start();
  Map<String, dynamic> resp;
  try {
    resp = await client.sendGetThumb(path);
  } catch (error) {
    stdout.writeln('sendGetThumb error after ${sw.elapsedMilliseconds}ms: $error');
    thumbs.cancelWait();
    rethrow;
  }
  stdout.writeln('1025 JSON after ${sw.elapsedMilliseconds}ms: $resp');

  Socket socket;
  try {
    socket = await clientFuture;
    stdout.writeln(
      'Camera connected from ${socket.remoteAddress.address}:'
      '${socket.remotePort} after ${sw.elapsedMilliseconds}ms',
    );
  } catch (error) {
    stdout.writeln('waitForClient FAILED after ${sw.elapsedMilliseconds}ms: $error');
    await client.sendFolderList('FolderList_Exit');
    await client.disconnect();
    await thumbs.stop();
    exit(5);
  }

  final size = resp['size'] is int
      ? resp['size'] as int
      : int.tryParse('${resp['size']}') ?? 0;
  Uint8List jpeg;
  try {
    jpeg = await thumbs.readJpeg(
      socket,
      expectedSize: size,
      timeout: const Duration(seconds: 8),
    );
  } catch (error) {
    stdout.writeln('readJpeg FAILED: $error');
    await client.sendFolderList('FolderList_Exit');
    await client.disconnect();
    await thumbs.stop();
    exit(6);
  }

  stdout.writeln(
    'JPEG bytes=${jpeg.length} magic='
    '${jpeg.isNotEmpty ? jpeg[0].toRadixString(16) : "--"}'
    '${jpeg.length > 1 ? jpeg[1].toRadixString(16) : ""}',
  );
  final out = File('thumb_probe.jpg');
  await out.writeAsBytes(jpeg);
  stdout.writeln('Wrote ${out.absolute.path}');
  stdout.writeln('base64_prefix=${base64Encode(jpeg.take(32).toList())}…');

  try {
    await client.sendFolderList('FolderList_Exit');
  } catch (_) {}
  await client.disconnect();
  await thumbs.stop();
  stdout.writeln('done');
}

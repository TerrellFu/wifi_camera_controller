import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';
import 'package:camera_bridge/playback_catalog_service.dart';
import 'package:camera_bridge/thumbnail_server.dart';

/// End-to-end thumb probe after START_SESSION + msg_id 261.
Future<void> main(List<String> args) async {
  final tcp = CameraTcpClient();
  final thumbs = ThumbnailServer();
  final playback = PlaybackCatalogService(tcp, thumbs);

  stdout.writeln('=== connect ${BridgeConfig.commandIp}:${BridgeConfig.commandPort}');
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  stdout.writeln('localClientIp=${tcp.localClientIp}');
  final token = await tcp.startSession();
  stdout.writeln('token=$token clientInfoIp=${tcp.localClientIp}');

  await thumbs.start();
  stdout.writeln('thumb listen=${thumbs.isRunning}');

  await playback.enter();
  final catalog = await playback.fetchCatalog(fetchThumbnails: false);
  if (catalog.isEmpty) {
    stderr.writeln('empty catalog');
    exit(2);
  }
  final firstFolder = catalog.first;
  final videos = firstFolder['videos'] as List;
  if (videos.isEmpty) {
    stderr.writeln('no videos');
    exit(3);
  }
  final path = '${(videos.first as Map)['remote_path']}';
  stdout.writeln('fetch thumb path=$path');

  final jpeg = await playback.fetchThumb(path);
  if (jpeg == null || jpeg.isEmpty) {
    stderr.writeln('FAIL: no jpeg');
    await playback.exit();
    await tcp.disconnect();
    await thumbs.stop();
    exit(5);
  }

  stdout.writeln(
    'OK jpeg=${jpeg.length} magic='
    '${jpeg[0].toRadixString(16)}${jpeg[1].toRadixString(16)} '
    'b64=${base64Encode(Uint8List.fromList(jpeg.take(24).toList()))}…',
  );
  await File('thumb_probe.jpg').writeAsBytes(jpeg);

  await playback.exit();
  await tcp.disconnect();
  await thumbs.stop();
  stdout.writeln('done');
}

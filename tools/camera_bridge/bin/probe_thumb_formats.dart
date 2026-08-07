import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';
import 'package:camera_bridge/thumbnail_server.dart';

Future<void> main() async {
  final tcp = CameraTcpClient();
  final thumbs = ThumbnailServer();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  await tcp.startSession();
  await thumbs.start();

  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));

  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';
  print('--- FileInfo ---');
  print(await tcp.sendFileInfo(path));

  for (final cmd in <Map<String, dynamic>>[
    {'param': path, 'msg_id': 1025, 'token': tcp.sessionToken, 'type': 'thumb'},
    {'msg_id': 1025, 'token': tcp.sessionToken, 'param': path, 'type': 'thumb', 'offset': 0, 'fetch_size': 0},
    {'msg_id': 1025, 'token': tcp.sessionToken, 'param': path, 'offset': 0, 'fetch_size': 0},
  ]) {
    print('--- Try ${jsonEncode(cmd)} ---');
    final clientFuture = thumbs.waitForClient(timeout: const Duration(seconds: 6));
    final sw = Stopwatch()..start();
    try {
      await tcp.exclusive(() async {
        await tcp.writeCommand(cmd);
        try {
          final s = await clientFuture;
          print('8787 CONNECT from ${s.remoteAddress.address} @${sw.elapsedMilliseconds}ms');
          final jpeg = await thumbs.readJpeg(s, expectedSize: 0, timeout: const Duration(seconds: 6));
          print('JPEG ${jpeg.length} @${sw.elapsedMilliseconds}ms');
          File('thumb_probe.jpg').writeAsBytesSync(jpeg);
        } catch (e) {
          print('8787 fail @${sw.elapsedMilliseconds}ms: $e');
          thumbs.cancelWait();
        }
        try {
          final resp = await tcp.readResponse(expectMsgId: 1025, timeout: const Duration(seconds: 8));
          print('JSON @${sw.elapsedMilliseconds}ms: $resp');
        } catch (e) {
          print('JSON fail @${sw.elapsedMilliseconds}ms: $e');
        }
      });
    } catch (e) {
      print('exclusive error: $e');
      thumbs.cancelWait();
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  try { await tcp.sendFolderList('FolderList_Exit'); } catch (_) {}
  await tcp.disconnect();
  await thumbs.stop();
}

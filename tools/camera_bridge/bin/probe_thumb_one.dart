import 'dart:io';
import 'dart:typed_data';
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
  final clientFuture = thumbs.waitForClient(timeout: const Duration(seconds: 8));
  Uint8List? jpeg;
  final resp = await tcp.sendGetThumb(path, onAfterWrite: () async {
    try {
      final s = await clientFuture;
      print('CONNECTED ${s.remoteAddress.address}');
      jpeg = await thumbs.readJpeg(s, expectedSize: 0, timeout: const Duration(seconds: 8));
      print('JPEG ${jpeg!.length}');
      File('thumb_probe.jpg').writeAsBytesSync(jpeg!);
    } catch (e) {
      print('8787: $e');
      thumbs.cancelWait();
    }
  });
  print('RESP $resp jpeg=${jpeg?.length}');
  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
  await thumbs.stop();
}

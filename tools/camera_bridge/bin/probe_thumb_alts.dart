import 'dart:io';
import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';
import 'package:camera_bridge/thumbnail_server.dart';

Future<void> main() async {
  final tcp = CameraTcpClient();
  final thumbs = ThumbnailServer();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await tcp.startSession();
  await thumbs.start();
  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));

  const folder = '/tmp/SD0/VIDEOS/08-04-2026/';
  final files = await tcp.sendLs('$folder -D -S');
  print('LISTING=${files['listing']}');

  final candidates = <String>[
    '${folder}SHOT0002.MP4',
    '${folder}SHOT0002.THM',
    '${folder}SHOT0002.thm',
  ];

  for (final path in candidates) {
    for (final msgId in [1025, 1285]) {
      print('=== msg=$msgId path=$path ===');
      final clientFuture = thumbs.waitForClient(timeout: const Duration(seconds: 4));
      try {
        await tcp.exclusive(() async {
          await tcp.writeCommand({
            'param': path,
            'msg_id': msgId,
            'token': token,
            'type': 'thumb',
          });
          try {
            final s = await clientFuture;
            print('INBOUND from ${s.remoteAddress.address}');
            final jpeg = await thumbs.readJpeg(s, expectedSize: 0, timeout: const Duration(seconds: 4));
            print('JPEG ${jpeg.length}');
            File('thumb_probe.jpg').writeAsBytesSync(jpeg);
          } catch (e) {
            print('no inbound: $e');
            thumbs.cancelWait();
          }
          try {
            final r = await tcp.readResponse(expectMsgId: msgId, timeout: const Duration(seconds: 4));
            print('JSON $r');
          } catch (e) {
            print('no json: $e');
          }
        });
      } catch (e) {
        print('err $e');
        thumbs.cancelWait();
      }
    }
  }

  // Also try without type, msg 1285 with offset
  print('=== 1285 offset on MP4 ===');
  try {
    final r = await tcp.sendCommand({
      'msg_id': 1285,
      'token': token,
      'param': '${folder}SHOT0002.MP4',
      'offset': 0,
    }, expectMsgId: 1285, timeout: const Duration(seconds: 5));
    print('JSON $r');
  } catch (e) {
    print('err $e');
  }

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
  await thumbs.stop();
}

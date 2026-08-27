import 'dart:io';
import 'dart:typed_data';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

/// Confirm outbound pull from camera:8787 after msg_id 1025.
Future<void> main() async {
  final tcp = CameraTcpClient();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await tcp.startSession();
  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));

  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';

  await tcp.exclusive(() async {
    await tcp.writeCommand({
      'token': token,
      'msg_id': 1025,
      'type': 'thumb',
      'param': path,
    });

    final data = await Socket.connect(
      BridgeConfig.commandIp,
      BridgeConfig.thumbnailPort,
      timeout: const Duration(seconds: 3),
    );
    print('connected to camera:8787');

    final respFut = tcp.readResponse(
      expectMsgId: 1025,
      timeout: const Duration(seconds: 8),
    );

    final builder = BytesBuilder(copy: false);
    final sub = data.listen(builder.add, onError: (_) {}, cancelOnError: true);

    final resp = await respFut;
    print('JSON $resp');
    final size = resp['size'] is int
        ? resp['size'] as int
        : int.tryParse('${resp['size']}') ?? 0;

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (size > 0 && builder.length >= size) break;
      if (size <= 0 && builder.length >= 2) {
        final peek = builder.toBytes();
        for (var i = 0; i < peek.length - 1; i++) {
          if (peek[i] == 0xff && peek[i + 1] == 0xd9) {
            size; // keep looping until break below
            break;
          }
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await sub.cancel();
    data.destroy();

    var jpeg = builder.takeBytes();
    if (size > 0 && jpeg.length >= size) {
      jpeg = Uint8List.fromList(jpeg.sublist(0, size));
    }
    print('jpeg=${jpeg.length} magic=${jpeg.isNotEmpty ? jpeg[0].toRadixString(16) : "--"}${jpeg.length > 1 ? jpeg[1].toRadixString(16) : ""}');
    if (jpeg.length >= 2 && jpeg[0] == 0xff && jpeg[1] == 0xd8) {
      await File('thumb_probe.jpg').writeAsBytes(jpeg);
      print('WROTE thumb_probe.jpg');
    } else {
      print('FAIL not jpeg');
      exitCode = 5;
    }
  });

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
}

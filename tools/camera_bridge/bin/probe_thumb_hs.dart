import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

Future<void> main() async {
  final tcp = CameraTcpClient();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await tcp.startSession();
  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));
  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';

  await tcp.exclusive(() async {
    await tcp.writeCommand({
      'param': path,
      'msg_id': 1025,
      'token': token,
      'type': 'thumb',
    });
    final s = await Socket.connect(
      BridgeConfig.commandIp,
      8787,
      timeout: const Duration(seconds: 3),
    );
    print('connected');
    s.add(utf8.encode('$token\n'));
    await s.flush();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    s.add(utf8.encode('$path\n'));
    await s.flush();
    final builder = BytesBuilder();
    try {
      await for (final c in s.timeout(const Duration(seconds: 4))) {
        builder.add(c);
        print('chunk ${c.length} total=${builder.length}');
        if (builder.length > 100) break;
      }
    } catch (e) {
      print('read done: $e total=${builder.length}');
    }
    final b = builder.takeBytes();
    if (b.isNotEmpty) {
      print(
        'head=${b.take(20).map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ')}',
      );
      File('thumb_probe.jpg').writeAsBytesSync(b);
    }
    s.destroy();
    try {
      print(
        await tcp.readResponse(
          expectMsgId: 1025,
          timeout: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      print('json: $e');
    }
  });
  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
}

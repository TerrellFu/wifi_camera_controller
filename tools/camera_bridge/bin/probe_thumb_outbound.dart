import 'dart:io';
import 'dart:typed_data';
import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

Future<void> main() async {
  final tcp = CameraTcpClient();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  await tcp.startSession();
  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));
  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';

  // Variants: we connect TO camera:8787 after sending 1025
  for (final port in [8787, 8788, 1799]) {
    print('=== try camera:$port ===');
    Uint8List? jpeg;
    try {
      final resp = await tcp.sendGetThumb(path, onAfterWrite: () async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        try {
          print('Connecting to ${BridgeConfig.commandIp}:$port ...');
          final s = await Socket.connect(
            BridgeConfig.commandIp,
            port,
            timeout: const Duration(seconds: 3),
          );
          print('Connected to camera data port');
          final builder = BytesBuilder();
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          await for (final chunk in s) {
            builder.add(chunk);
            final b = builder.toBytes();
            if (b.length >= 2 && b[0] == 0xff && b[1] == 0xd8) {
              for (var i = 0; i < b.length - 1; i++) {
                if (b[i] == 0xff && b[i + 1] == 0xd9) {
                  jpeg = Uint8List.fromList(b.sublist(0, i + 2));
                  s.destroy();
                  return;
                }
              }
            }
            if (DateTime.now().isAfter(deadline)) break;
          }
          jpeg = builder.takeBytes();
          s.destroy();
        } catch (e) {
          print('connect/read fail: $e');
        }
      });
      print('RESP $resp jpeg=${jpeg?.length}');
      if (jpeg != null && jpeg.isNotEmpty) {
        File('thumb_probe.jpg').writeAsBytesSync(jpeg);
        print('WROTE thumb_probe.jpg magic=${jpeg[0].toRadixString(16)}');
        break;
      }
    } catch (e) {
      print('format fail: $e');
    }
  }

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
}

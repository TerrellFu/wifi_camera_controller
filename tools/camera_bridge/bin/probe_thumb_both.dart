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

  final inbound = thumbs.waitForClient(timeout: const Duration(seconds: 8));
  Uint8List? jpeg;

  Future<void> tryOutbound() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    for (final port in [8787, 8788]) {
      try {
        print('OUTBOUND ${BridgeConfig.commandIp}:$port');
        final s = await Socket.connect(
          BridgeConfig.commandIp,
          port,
          timeout: const Duration(seconds: 2),
        );
        print('OUTBOUND connected');
        final builder = BytesBuilder();
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        await for (final chunk in s) {
          builder.add(chunk);
          final b = builder.toBytes();
          for (var i = 0; i < b.length - 1; i++) {
            if (b[i] == 0xff && b[i + 1] == 0xd9 && b[0] == 0xff && b[1] == 0xd8) {
              jpeg = Uint8List.fromList(b.sublist(0, i + 2));
              s.destroy();
              return;
            }
          }
          if (DateTime.now().isAfter(deadline)) break;
        }
        final got = builder.takeBytes();
        if (got.isNotEmpty) jpeg = got;
        s.destroy();
      } catch (e) {
        print('OUTBOUND fail $port: $e');
      }
    }
  }

  try {
    final resp = await tcp.sendGetThumb(path, onAfterWrite: () async {
      final out = tryOutbound();
      try {
        final s = await inbound;
        print('INBOUND ${s.remoteAddress.address}');
        jpeg ??= await thumbs.readJpeg(s, expectedSize: 0, timeout: const Duration(seconds: 6));
      } catch (e) {
        print('INBOUND fail: $e');
        thumbs.cancelWait();
      }
      await out;
    });
    print('RESP $resp jpegLen=${jpeg?.length}');
  } catch (e) {
    print('sendGetThumb error: $e jpegLen=${jpeg?.length}');
  }

  final data = jpeg;
  if (data != null && data.isNotEmpty) {
    File('thumb_probe.jpg').writeAsBytesSync(data);
    print('WROTE ${data.length} magic=${data[0].toRadixString(16)}${data[1].toRadixString(16)}');
  }

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
  await thumbs.stop();
}

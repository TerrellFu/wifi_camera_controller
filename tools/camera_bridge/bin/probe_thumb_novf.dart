import 'dart:io';
import 'dart:typed_data';
import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';
import 'package:camera_bridge/thumbnail_server.dart';

Future<void> main() async {
  final tcp = CameraTcpClient();
  final thumbs = ThumbnailServer();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await tcp.startSession();
  await thumbs.start();

  // Stop live VF if any (Ambarella 260)
  try {
    final r = await tcp.sendCommand({'msg_id': 260, 'token': token}, expectMsgId: 260, timeout: const Duration(seconds: 3));
    print('STOP_VF $r');
  } catch (e) {
    print('STOP_VF err $e');
  }

  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));
  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';

  print('local addrs:');
  for (final i in await NetworkInterface.list(includeLinkLocal: true)) {
    for (final a in i.addresses) {
      if (a.type == InternetAddressType.IPv4) print('  ${i.name} ${a.address}');
    }
  }

  final clientFuture = thumbs.waitForClient(timeout: const Duration(seconds: 10));
  Uint8List? jpeg;
  try {
    final resp = await tcp.sendGetThumb(path, onAfterWrite: () async {
      try {
        final s = await clientFuture;
        print('INBOUND ${s.remoteAddress.address}:${s.remotePort} -> local ${s.address.address}:${s.port}');
        jpeg = await thumbs.readJpeg(s, expectedSize: 0, timeout: const Duration(seconds: 8));
        print('JPEG ${jpeg!.length}');
        File('thumb_probe.jpg').writeAsBytesSync(jpeg!);
      } catch (e) {
        print('8787 $e');
        thumbs.cancelWait();
      }
    });
    print('RESP $resp');
  } catch (e) {
    print('FAIL $e jpeg=${jpeg?.length}');
  }

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
  await thumbs.stop();
}

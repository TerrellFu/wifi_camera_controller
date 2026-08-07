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

  Uint8List? jpeg;
  Map<String, dynamic>? resp;

  await tcp.exclusive(() async {
    await tcp.writeCommand({
      'param': path,
      'msg_id': 1025,
      'token': tcp.sessionToken,
      'type': 'thumb',
    });

    // Camera hosts :8787 — App connects outbound.
    print('Connecting outbound to camera:8787');
    final s = await Socket.connect(
      BridgeConfig.commandIp,
      8787,
      timeout: const Duration(seconds: 5),
    );
    print('connected');

    final builder = BytesBuilder(copy: false);
    final sub = s.listen(builder.add, onError: (_) {}, cancelOnError: true);

    // Simultaneously wait for JSON (may include size).
    final jsonFuture = tcp.readResponse(
      expectMsgId: 1025,
      timeout: const Duration(seconds: 10),
    );

    // Poll bytes for a few seconds
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline)) {
      if (builder.length > 0) {
        final peek = builder.toBytes();
        print('have ${peek.length} bytes head=${peek.take(16).map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}');
        // JPEG EOI?
        if (peek.length >= 2 && peek[0] == 0xff && peek[1] == 0xd8) {
          for (var i = 0; i < peek.length - 1; i++) {
            if (peek[i] == 0xff && peek[i + 1] == 0xd9) {
              jpeg = Uint8List.fromList(peek.sublist(0, i + 2));
              break;
            }
          }
        }
        if (jpeg != null) break;
      }
      // If JSON arrived with size, stop at size
      try {
        resp = await jsonFuture.timeout(const Duration(milliseconds: 1));
        final size = resp!['size'];
        final n = size is int ? size : int.tryParse('$size') ?? 0;
        print('JSON early: $resp');
        if (n > 0) {
          while (builder.length < n && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          final all = builder.toBytes();
          jpeg = Uint8List.fromList(all.sublist(0, all.length < n ? all.length : n));
          break;
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    await sub.cancel();
    s.destroy();
    resp ??= await jsonFuture;
    print('FINAL JSON $resp bytes=${builder.length} jpeg=${jpeg?.length}');
  });

  final data = jpeg ?? Uint8List(0);
  if (data.isNotEmpty) {
    File('thumb_probe.jpg').writeAsBytesSync(data);
    print('WROTE ${data.length}');
  }

  await tcp.sendFolderList('FolderList_Exit');
  await tcp.disconnect();
}

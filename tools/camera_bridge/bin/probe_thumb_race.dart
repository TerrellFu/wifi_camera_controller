import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

/// Multi-path thumb probe: inbound :8787, outbound camera:8787, same-socket peek.
Future<void> main() async {
  // Free :8787 if Bridge holds it — caller should stop Bridge first.
  final tcp = CameraTcpClient();
  await tcp.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  print('clientIp=${tcp.localClientIp}');
  final token = await tcp.startSession();
  print('token=$token');

  await tcp.sendFolderList('FolderList_Enter');
  await Future<void>.delayed(const Duration(milliseconds: 500));

  const path = '/tmp/SD0/VIDEOS/08-04-2026/SHOT0002.MP4';

  // Listen on ANY so we don't miss connects to wrong bind.
  final server = await ServerSocket.bind(InternetAddress.anyIPv4, 8787);
  print('listening ANY:8787');
  Socket? inbound;
  final inboundDone = Completer<Socket>();
  server.listen((s) {
    print('INBOUND from ${s.remoteAddress.address}:${s.remotePort}');
    if (!inboundDone.isCompleted) {
      inbound = s;
      inboundDone.complete(s);
    } else {
      s.destroy();
    }
  });

  await tcp.exclusive(() async {
    await tcp.writeCommand({
      'token': token,
      'msg_id': 1025,
      'type': 'thumb',
      'param': path,
    });

    // Race: inbound accept vs outbound connect vs JSON on 7878
    final sw = Stopwatch()..start();

    final jsonFut = tcp
        .readResponse(expectMsgId: 1025, timeout: const Duration(seconds: 12))
        .then((r) {
      print('JSON@${sw.elapsedMilliseconds}ms $r');
      return r;
    }).catchError((e) {
      print('JSON fail@${sw.elapsedMilliseconds}ms $e');
      return <String, dynamic>{};
    });

    final inFut = inboundDone.future.timeout(const Duration(seconds: 10)).then((s) {
      print('got inbound@${sw.elapsedMilliseconds}ms');
      return s;
    }).catchError((e) {
      print('inbound fail@${sw.elapsedMilliseconds}ms $e');
      return null;
    });

    Socket? outbound;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      outbound = await Socket.connect(
        BridgeConfig.commandIp,
        8787,
        timeout: const Duration(seconds: 2),
      );
      print('OUTBOUND connected@${sw.elapsedMilliseconds}ms');
    } catch (e) {
      print('OUTBOUND fail@${sw.elapsedMilliseconds}ms $e');
    }

    await Future.wait<void>([jsonFut.then((_) {}), inFut.then((_) {})]);

    Future<Uint8List?> readSome(Socket s, String label) async {
      final b = BytesBuilder();
      try {
        await for (final c in s.timeout(const Duration(seconds: 3))) {
          b.add(c);
          print('$label +${c.length} total=${b.length}');
          if (b.length >= 2 && b.toBytes()[0] == 0xff && b.toBytes()[1] == 0xd8) {
            // keep reading until EOI or size
            final bytes = b.toBytes();
            for (var i = 0; i < bytes.length - 1; i++) {
              if (bytes[i] == 0xff && bytes[i + 1] == 0xd9) {
                return Uint8List.fromList(bytes.sublist(0, i + 2));
              }
            }
          }
          if (b.length > 200000) break;
        }
      } catch (e) {
        print('$label read end: $e total=${b.length}');
      }
      final out = b.takeBytes();
      return out.isEmpty ? null : out;
    }

    Uint8List? jpeg;
    if (inbound != null) {
      jpeg = await readSome(inbound!, 'IN');
    }
    if (jpeg == null && outbound != null) {
      jpeg = await readSome(outbound, 'OUT');
    }

    if (jpeg != null && jpeg.isNotEmpty) {
      print('SUCCESS jpeg=${jpeg.length} magic=${jpeg[0].toRadixString(16)}${jpeg[1].toRadixString(16)}');
      await File('thumb_probe.jpg').writeAsBytes(jpeg);
    } else {
      print('FAIL no jpeg bytes');
    }

    outbound?.destroy();
    inbound?.destroy();
  });

  try {
    await tcp.sendFolderList('FolderList_Exit');
  } catch (_) {}
  await tcp.disconnect();
  await server.close();
}

/// Flap until first RST_IMMEDIATE, then ONLY wait on Wi‑Fi and poll TCP.
/// Measures how long the stuck window lasts without netsh bounce.
///
///   dart run bin/diag_measure_recovery.dart --max-rounds=20 --poll-ms=5000 --max-wait-ms=180000
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final maxRounds = int.parse(_arg(args, 'max-rounds', '20'));
  final offlineMs = int.parse(_arg(args, 'offline-ms', '10000'));
  final pollMs = int.parse(_arg(args, 'poll-ms', '5000'));
  final maxWaitMs = int.parse(_arg(args, 'max-wait-ms', '180000'));

  final ssid = (await WindowsWlan.status()).ssid?.trim() ?? '';
  if (ssid.isEmpty) throw StateError('Not on camera Wi‑Fi');
  print('========== diag_measure_recovery ==========');
  print('ssid=$ssid maxRounds=$maxRounds pollMs=$pollMs maxWaitMs=$maxWaitMs');

  for (var round = 1; round <= maxRounds; round++) {
    print('\n--- induce round $round/$maxRounds ---');
    final live = CameraTcpClient();
    try {
      await live.connect(host, port);
      await live.startSession();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    } catch (e) {
      print('setup already broken: $e — enter recovery clock now');
      await live.disconnect(sendStopSession: false);
      await _measureRecovery(
        host: host,
        port: port,
        pollMs: pollMs,
        maxWaitMs: maxWaitMs,
      );
      return;
    }
    await WindowsWlan.disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await live.disconnect(sendStopSession: false);
    await Future<void>.delayed(Duration(milliseconds: offlineMs));
    await WindowsWlan.connectProfile(ssid);
    await WindowsWlan.waitForSsid(ssid, timeout: const Duration(seconds: 30));
    await Future<void>.delayed(const Duration(seconds: 2));

    final probe = CameraTcpClient();
    try {
      await probe.connect(host, port);
      final t = await probe.startSession();
      await probe.disconnect(sendStopSession: true);
      print('round $round reconnect OK token=$t');
    } catch (e) {
      await probe.disconnect(sendStopSession: false);
      final wlan = await WindowsWlan.status();
      print(
        'round $round FIRST RST while wifi '
        'connected=${wlan.connected} ssid=${wlan.ssid}: $e',
      );
      print('>>> starting recovery clock (Wi‑Fi untouched) <<<');
      await _measureRecovery(
        host: host,
        port: port,
        pollMs: pollMs,
        maxWaitMs: maxWaitMs,
      );
      return;
    }
  }
  print('No RST within $maxRounds rounds');
}

Future<void> _measureRecovery({
  required String host,
  required int port,
  required int pollMs,
  required int maxWaitMs,
}) async {
  final sw = Stopwatch()..start();
  var n = 0;
  while (sw.elapsedMilliseconds < maxWaitMs) {
    n += 1;
    final wlan = await WindowsWlan.status();
    final c = CameraTcpClient();
    try {
      await c.connect(host, port);
      final t = await c.startSession();
      await c.disconnect(sendStopSession: true);
      sw.stop();
      print(
        'RECOVERED after ${sw.elapsedMilliseconds}ms '
        '(poll #$n) token=$t wifi=${wlan.connected}/${wlan.ssid}',
      );
      return;
    } catch (e) {
      await c.disconnect(sendStopSession: false);
      final kind = '$e'.contains('closed_immediately') ? 'RST' : 'OTHER';
      print(
        'poll #$n @${sw.elapsedMilliseconds}ms $kind '
        'wifi=${wlan.connected}/${wlan.ssid}',
      );
      await Future<void>.delayed(Duration(milliseconds: pollMs));
    }
  }
  print('NOT recovered within ${maxWaitMs}ms (Wi‑Fi held)');
  exitCode = 3;
}

String _arg(List<String> args, String name, String fallback) {
  final p = '--$name=';
  for (final a in args) {
    if (a.startsWith(p)) return a.substring(p.length);
  }
  return fallback;
}

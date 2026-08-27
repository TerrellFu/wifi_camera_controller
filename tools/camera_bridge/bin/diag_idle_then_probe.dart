/// After inducing RST: idle (no TCP) for N seconds, then one probe.
/// Tests whether hammering :7878 prolongs the stuck window.
///
///   dart run bin/diag_idle_then_probe.dart --idle-ms=60000
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final maxRounds = int.parse(_arg(args, 'max-rounds', '20'));
  final offlineMs = int.parse(_arg(args, 'offline-ms', '10000'));
  final idleMs = int.parse(_arg(args, 'idle-ms', '60000'));

  final ssid = (await WindowsWlan.status()).ssid?.trim() ?? '';
  if (ssid.isEmpty) throw StateError('Not on camera Wi‑Fi');
  print('========== diag_idle_then_probe idleMs=$idleMs ==========');

  for (var round = 1; round <= maxRounds; round++) {
    print('\n--- induce $round ---');
    final live = CameraTcpClient();
    try {
      await live.connect(host, port);
      await live.startSession();
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    } catch (e) {
      print('already stuck at setup: $e');
      await live.disconnect(sendStopSession: false);
      await _idleProbe(host, port, idleMs);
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
      print('round $round OK token=$t');
    } catch (e) {
      await probe.disconnect(sendStopSession: false);
      final wlan = await WindowsWlan.status();
      print('RST at round $round wifi=${wlan.connected}/${wlan.ssid}: $e');
      await _idleProbe(host, port, idleMs);
      return;
    }
  }
  print('No RST in $maxRounds rounds');
}

Future<void> _idleProbe(String host, int port, int idleMs) async {
  print('IDLE ${idleMs}ms with ZERO TCP attempts (Wi‑Fi stay)…');
  await Future<void>.delayed(Duration(milliseconds: idleMs));
  final wlan = await WindowsWlan.status();
  print('after idle wifi=${wlan.connected}/${wlan.ssid} — one probe');
  final c = CameraTcpClient();
  try {
    await c.connect(host, port);
    final t = await c.startSession();
    await c.disconnect(sendStopSession: true);
    print('AFTER_IDLE OK token=$t');
  } catch (e) {
    await c.disconnect(sendStopSession: false);
    print('AFTER_IDLE FAIL $e');
    exitCode = 3;
  }
}

String _arg(List<String> args, String name, String fallback) {
  final p = '--$name=';
  for (final a in args) {
    if (a.startsWith(p)) return a.substring(p.length);
  }
  return fallback;
}

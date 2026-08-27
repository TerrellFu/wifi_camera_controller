/// Mimic E2E Wi‑Fi-drop round: live session → netsh disconnect → offline wait →
/// rejoin → START_SESSION. No Bridge recovery / adapter reset — measure only.
///
///   dart run bin/diag_e2e_flap_session.dart --rounds=15 --offline-ms=10000
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final rounds = int.parse(_arg(args, 'rounds', '15'));
  final offlineMs = int.parse(_arg(args, 'offline-ms', '10000'));
  final holdAfterFail = int.parse(_arg(args, 'hold-tries', '15'));
  final holdGapMs = int.parse(_arg(args, 'hold-gap-ms', '2000'));
  final settleMs = int.parse(_arg(args, 'settle-ms', '2000'));

  print('========== diag_e2e_flap_session ==========');
  print('rounds=$rounds offlineMs=$offlineMs settleMs=$settleMs '
      'holdTries=$holdAfterFail');

  final ssid = await _requireSsid();
  print('ssid=$ssid host=$host');
  await _printState(host, 'start');

  final results = <String>[];
  for (var round = 1; round <= rounds; round++) {
    print('\n========== round $round/$rounds ==========');
    final tcp = CameraTcpClient();
    final swRound = Stopwatch()..start();

    // 1) Live session + brief Heart_Beat-like traffic
    try {
      await tcp.connect(host, port);
      final token = await tcp.startSession();
      print('[round $round] session up token=$token — hold 1500ms');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      // One Heart_Beat-style adjust if session supports it (optional skip on fail)
      try {
        await tcp.sendCommand({
          'token': token,
          'msg_id': 2053,
          'param': 'Heart_Beat:6000',
        });
      } catch (e) {
        print('[round $round] Heart_Beat send skipped: $e');
      }
    } catch (e) {
      print('[round $round] FAIL setup session: $e');
      await tcp.disconnect(sendStopSession: false);
      results.add('R$round SETUP_FAIL');
      // Try to get back on Wi‑Fi for next round
      await WindowsWlan.connectProfile(ssid);
      await WindowsWlan.waitForSsid(ssid, timeout: const Duration(seconds: 25));
      await _waitIp(host);
      continue;
    }

    // 2) Drop Wi‑Fi while session live (E2E pattern)
    print('[round $round] netsh disconnect (session still "live" from PC view)…');
    final disc = await WindowsWlan.disconnect();
    print('  ${disc.message}');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    // Drop TCP without STOP (link already dead)
    await tcp.disconnect(sendStopSession: false);

    // 3) Offline wait (camera clears link after missing Heart_Beat)
    print('[round $round] offline wait ${offlineMs}ms…');
    await Future<void>.delayed(Duration(milliseconds: offlineMs));

    // 4) Rejoin — stay connected thereafter for TCP attempts
    print('[round $round] rejoin $ssid…');
    final join = await WindowsWlan.connectProfile(ssid);
    print('  ${join.message}');
    final up = await WindowsWlan.waitForSsid(
      ssid,
      timeout: const Duration(seconds: 30),
    );
    print('  ssidReady=$up');
    await _waitIp(host);
    await _printState(host, 'round $round after rejoin');
    print('[round $round] settle ${settleMs}ms…');
    await Future<void>.delayed(Duration(milliseconds: settleMs));

    // 5) TCP-only retries while Wi‑Fi stays up (no further netsh)
    var okTry = -1;
    String? lastErr;
    for (var t = 1; t <= holdAfterFail; t++) {
      final wlan = await WindowsWlan.status();
      final ip = await _clientIp(host);
      final probe = CameraTcpClient();
      final sw = Stopwatch()..start();
      try {
        await probe.connect(host, port);
        final token = await probe.startSession();
        await probe.disconnect(sendStopSession: true);
        sw.stop();
        print(
          '[round $round try $t] OK ${sw.elapsedMilliseconds}ms token=$token '
          'wlan=${wlan.connected}/${wlan.ssid} ip=$ip',
        );
        okTry = t;
        break;
      } catch (e) {
        sw.stop();
        await probe.disconnect(sendStopSession: false);
        lastErr = '$e';
        final kind = lastErr.contains('closed_immediately_after_accept')
            ? 'RST_IMMEDIATE'
            : 'OTHER';
        print(
          '[round $round try $t] FAIL ${sw.elapsedMilliseconds}ms $kind '
          'wlan=${wlan.connected}/${wlan.ssid} ip=$ip',
        );
        print('  $e');
        // Critical assertion: Wi‑Fi must still look connected when RST happens
        if (!wlan.connected) {
          print('  !! Wi‑Fi NOT connected during fail — unexpected');
        }
        await Future<void>.delayed(Duration(milliseconds: holdGapMs));
      }
    }

    swRound.stop();
    if (okTry == 1) {
      results.add('R$round OK_first ${swRound.elapsedMilliseconds}ms');
    } else if (okTry > 1) {
      results.add(
        'R$round OK_try$okTry ${swRound.elapsedMilliseconds}ms '
        '(Wi‑Fi held; delayed ${(okTry - 1) * holdGapMs}ms)',
      );
    } else {
      results.add('R$round FAIL_all ${swRound.elapsedMilliseconds}ms last=$lastErr');
    }
  }

  print('\n========== SUMMARY ==========');
  for (final line in results) {
    print('  $line');
  }
  final slow = results.where((r) => r.contains('OK_try') || r.contains('FAIL')).length;
  final first = results.where((r) => r.contains('OK_first')).length;
  print('first_try_ok=$first delayed_or_fail=$slow / $rounds');
  await _printState(host, 'end');
}

Future<String> _requireSsid() async {
  final wlan = await WindowsWlan.status();
  final ssid = wlan.ssid?.trim() ?? '';
  if (!wlan.connected || ssid.isEmpty) {
    throw StateError('Connect PC to camera Wi‑Fi first');
  }
  return ssid;
}

Future<void> _printState(String host, String tag) async {
  final wlan = await WindowsWlan.status();
  final ip = await _clientIp(host);
  print(
    '[state:$tag] connected=${wlan.connected} ssid=${wlan.ssid} ip=$ip',
  );
}

Future<String?> _clientIp(String host) async {
  final dot = host.lastIndexOf('.');
  if (dot <= 0) return null;
  final prefix = host.substring(0, dot + 1);
  for (final iface in await NetworkInterface.list(
    includeLinkLocal: false,
    type: InternetAddressType.IPv4,
  )) {
    for (final addr in iface.addresses) {
      if (addr.address.startsWith(prefix) && addr.address != host) {
        return addr.address;
      }
    }
  }
  return null;
}

Future<void> _waitIp(String host) async {
  final end = DateTime.now().add(const Duration(seconds: 25));
  while (DateTime.now().isBefore(end)) {
    if (await _clientIp(host) != null) return;
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  print('  WARN: no client IP');
}

String _arg(List<String> args, String name, String fallback) {
  final p = '--$name=';
  for (final a in args) {
    if (a.startsWith(p)) return a.substring(p.length);
  }
  return fallback;
}

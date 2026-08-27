/// Induce accept-then-RST for pktmon. Must not leave a live camera session behind.
///
///   dart run bin/diag_capture_rst.dart --max-rounds=15 --extra-tries=8
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final maxRounds = int.parse(_arg(args, 'max-rounds', '15'));
  final offlineMs = int.parse(_arg(args, 'offline-ms', '10000'));
  final extraTries = int.parse(_arg(args, 'extra-tries', '8'));
  // Hard cap so this never "runs forever" if Wi‑Fi/TCP hangs.
  final deadline = DateTime.now().add(
    Duration(minutes: int.parse(_arg(args, 'max-minutes', '12'))),
  );

  final ssid = (await WindowsWlan.status()).ssid?.trim() ?? '';
  if (ssid.isEmpty) throw StateError('Not on camera Wi‑Fi');
  _log('========== diag_capture_rst ==========');
  _log('ssid=$ssid host=$host:$port maxRounds=$maxRounds');
  _log('CAPTURE_MARK induce_start ${DateTime.now().toIso8601String()}');

  // Drop any leftover session from a previous hung run (best-effort).
  await _forceStopSession(host, port);

  var foundRst = false;
  try {
    for (var round = 1; round <= maxRounds; round++) {
      _ensureTime(deadline);
      _log('\n--- induce $round/$maxRounds ---');

      final live = CameraTcpClient();
      var sessionUp = false;
      try {
        await live.connect(host, port).timeout(const Duration(seconds: 12));
        await live.startSession().timeout(const Duration(seconds: 12));
        sessionUp = true;
        // Camera only clears on missing Heart_Beat after this is set.
        await _armHeartBeat(live);
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      } catch (e) {
        _log('setup fail (maybe already stuck): $e');
        await live.disconnect(sendStopSession: false);
        _log('CAPTURE_MARK rst_window ${DateTime.now().toIso8601String()}');
        await _extra(host, port, extraTries, deadline);
        foundRst = true;
        return;
      }

      // Abrupt drop (E2E mimic) — then verify Wi‑Fi really went down.
      _log('netsh wlan disconnect…');
      final disc = await WindowsWlan.disconnect();
      _log('  ${disc.message}');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await live.disconnect(sendStopSession: false);
      sessionUp = false;

      final down = await _waitWifiDown(timeout: const Duration(seconds: 8));
      if (!down) {
        _log('ERROR: Wi‑Fi still connected after disconnect — abort');
        await WindowsWlan.connectProfile(ssid);
        await _forceStopSession(host, port);
        exitCode = 4;
        return;
      }

      _log('offline wait ${offlineMs}ms (camera should clear session via Heart_Beat)…');
      await Future<void>.delayed(Duration(milliseconds: offlineMs));

      _log('rejoin $ssid…');
      final join = await WindowsWlan.connectProfile(ssid);
      _log('  ${join.message}');
      final up = await WindowsWlan.waitForSsid(
        ssid,
        timeout: const Duration(seconds: 30),
      );
      _log('  ssidReady=$up');
      if (!up) {
        _log('ERROR: failed to rejoin Wi‑Fi — abort');
        exitCode = 5;
        return;
      }
      await Future<void>.delayed(const Duration(seconds: 2));

      final probe = CameraTcpClient();
      try {
        await probe.connect(host, port).timeout(const Duration(seconds: 12));
        final t =
            await probe.startSession().timeout(const Duration(seconds: 12));
        // Always STOP so we do not leave a live session for the next round.
        await probe.disconnect(sendStopSession: true);
        _log('round $round OK token=$t (STOP_SESSION sent)');
      } catch (e) {
        await probe.disconnect(sendStopSession: false);
        final wlan = await WindowsWlan.status();
        _log('FIRST RST round=$round wifi=${wlan.connected}/${wlan.ssid}');
        _log('$e');
        _log('CAPTURE_MARK rst_window ${DateTime.now().toIso8601String()}');
        await _extra(host, port, extraTries, deadline);
        foundRst = true;
        exitCode = 2;
        return;
      }
    }
    _log('No RST within $maxRounds rounds');
    _log('CAPTURE_MARK no_rst ${DateTime.now().toIso8601String()}');
  } finally {
    // Rejoin + stop any leftover session before exit.
    try {
      await WindowsWlan.connectProfile(ssid);
      await WindowsWlan.waitForSsid(ssid, timeout: const Duration(seconds: 20));
    } catch (_) {}
    await _forceStopSession(host, port);
    _log('CAPTURE_MARK capture_end ${DateTime.now().toIso8601String()}');
    _log('cleanup done (foundRst=$foundRst)');
  }
}

Future<void> _armHeartBeat(CameraTcpClient tcp) async {
  final token = tcp.sessionToken;
  if (token == null) return;
  try {
    await tcp.sendCommand({
      'token': token,
      'msg_id': 2053,
      'param': 'Heart_Beat:6000',
    }).timeout(const Duration(seconds: 8));
    _log('Heart_Beat:6000 armed');
  } catch (e) {
    _log('Heart_Beat arm failed: $e');
  }
}

Future<void> _forceStopSession(String host, int port) async {
  final c = CameraTcpClient();
  try {
    await c.connect(host, port).timeout(const Duration(seconds: 8));
    // If a session is already up, STOP; if not, start+stop is wasted — try STOP
    // with token 0 is invalid. Best-effort: start then stop to clear camera.
    try {
      await c.startSession().timeout(const Duration(seconds: 8));
    } catch (_) {}
    await c.disconnect(sendStopSession: true);
    _log('forceStopSession: STOP_SESSION attempted');
  } catch (e) {
    await c.disconnect(sendStopSession: false);
    _log('forceStopSession: skip ($e)');
  }
}

Future<bool> _waitWifiDown({required Duration timeout}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    final st = await WindowsWlan.status();
    if (!st.connected) return true;
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }
  final st = await WindowsWlan.status();
  return !st.connected;
}

Future<void> _extra(
  String host,
  int port,
  int n,
  DateTime deadline,
) async {
  for (var i = 1; i <= n; i++) {
    _ensureTime(deadline);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final c = CameraTcpClient();
    try {
      await c.connect(host, port).timeout(const Duration(seconds: 12));
      final t = await c.startSession().timeout(const Duration(seconds: 12));
      await c.disconnect(sendStopSession: true);
      _log('extra $i OK token=$t (STOP_SESSION sent)');
    } catch (e) {
      await c.disconnect(sendStopSession: false);
      _log('extra $i FAIL $e');
    }
  }
}

void _ensureTime(DateTime deadline) {
  if (DateTime.now().isAfter(deadline)) {
    throw StateError('diag_capture_rst exceeded max-minutes — abort');
  }
}

void _log(Object? msg) {
  final line = '$msg';
  stdout.writeln(line);
  // Helps when stdout is redirected to a file from elevated cmd.
}

String _arg(List<String> args, String name, String fallback) {
  final p = '--$name=';
  for (final a in args) {
    if (a.startsWith(p)) return a.substring(p.length);
  }
  return fallback;
}

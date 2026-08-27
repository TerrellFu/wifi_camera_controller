/// Diagnostic: isolate accept-then-RST without Flutter / Bridge recovery guesses.
///
/// Phases (Wi‑Fi must already be on the camera AP unless a phase flaps it):
///   A) Baseline — N× START_SESSION/STOP while staying on Wi‑Fi
///   B) Flap Wi‑Fi N times, then stay on Wi‑Fi and only retry TCP
///   C) After flap, if RST: wait-on-WiFi timeline (no netsh disconnect)
///
/// Usage (from tools/camera_bridge, Bridge may be running but session idle):
///   dart run bin/diag_rst_window.dart
///   dart run bin/diag_rst_window.dart --flaps=10 --hold-tries=20
///
/// Env / args:
///   --host=192.168.42.1 --port=7878 --ssid=Terrell
///   --baseline=5 --flaps=10 --hold-tries=30 --hold-gap-ms=2000
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', Platform.environment['CAMERA_HOST'] ?? '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final ssid = _arg(args, 'ssid', Platform.environment['CAMERA_SSID'] ?? '');
  final baselineN = int.parse(_arg(args, 'baseline', '5'));
  final flaps = int.parse(_arg(args, 'flaps', '10'));
  final holdTries = int.parse(_arg(args, 'hold-tries', '30'));
  final holdGapMs = int.parse(_arg(args, 'hold-gap-ms', '2000'));

  print('========== diag_rst_window ==========');
  print('host=$host port=$port baseline=$baselineN flaps=$flaps '
      'holdTries=$holdTries holdGapMs=$holdGapMs');
  await _printPcState(host, tag: 'start');

  final resolvedSsid = ssid.isNotEmpty ? ssid : await _requireCurrentSsid();
  print('ssid=$resolvedSsid');

  // ----- Phase A: baseline, Wi‑Fi untouched -----
  print('\n----- Phase A: baseline START_SESSION ×$baselineN (Wi‑Fi stay) -----');
  final a = <_Try>[];
  for (var i = 1; i <= baselineN; i++) {
    a.add(await _oneSession(host, port, label: 'A$i'));
    await Future<void>.delayed(const Duration(milliseconds: 800));
  }
  _summarize('Phase A', a);
  if (a.any((t) => !t.ok)) {
    print('FAIL Phase A — camera/TCP unstable even without flaps; stop here.');
    exitCode = 2;
    return;
  }

  // ----- Phase B: flap then hold Wi‑Fi, TCP-only -----
  print('\n----- Phase B: netsh disconnect/reconnect ×$flaps, then TCP-only -----');
  for (var i = 1; i <= flaps; i++) {
    print('\n[flap $i/$flaps] netsh wlan disconnect…');
    final disc = await WindowsWlan.disconnect();
    print('  disconnect: ${disc.message}');
    await Future<void>.delayed(const Duration(seconds: 2));
    print('  netsh wlan connect name=$resolvedSsid…');
    final join = await WindowsWlan.connectProfile(resolvedSsid);
    print('  connect: ${join.message}');
    final up = await WindowsWlan.waitForSsid(
      resolvedSsid,
      timeout: const Duration(seconds: 25),
    );
    print('  ssid ready=$up');
    await _waitClientIp(host, timeout: const Duration(seconds: 20));
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await _printPcState(host, tag: 'after flap $i');
  }

  print('\n----- Phase C: stay on Wi‑Fi, TCP-only retries ×$holdTries -----');
  print('(no netsh disconnect — tests "state stuck while Wi‑Fi connected")');
  final c = <_Try>[];
  var firstOk = -1;
  for (var i = 1; i <= holdTries; i++) {
    await _printPcState(host, tag: 'C$i before');
    final t = await _oneSession(host, port, label: 'C$i');
    c.add(t);
    if (t.ok && firstOk < 0) {
      firstOk = i;
      print('*** first SUCCESS on hold try $i after flaps ***');
      break;
    }
    print('  wait ${holdGapMs}ms (Wi‑Fi stay)…');
    await Future<void>.delayed(Duration(milliseconds: holdGapMs));
  }
  _summarize('Phase C (Wi‑Fi hold)', c);
  if (firstOk > 0) {
    print('RESULT: after $flaps flaps, TCP recovered on hold-try $firstOk '
        'without Wi‑Fi bounce (~${(firstOk - 1) * holdGapMs}ms idle).');
  } else if (c.every((t) => !t.ok)) {
    print('RESULT: after $flaps flaps, TCP still failing while Wi‑Fi stayed up '
        'for $holdTries tries — stuck state is NOT fixed by waiting alone.');
    exitCode = 3;
  }

  print('\n========== done ==========');
  await _printPcState(host, tag: 'end');
}

class _Try {
  _Try({
    required this.label,
    required this.ok,
    required this.ms,
    required this.detail,
    required this.ssid,
    required this.clientIp,
    required this.wlanConnected,
  });

  final String label;
  final bool ok;
  final int ms;
  final String detail;
  final String? ssid;
  final String? clientIp;
  final bool wlanConnected;
}

Future<_Try> _oneSession(String host, int port, {required String label}) async {
  final wlan = await WindowsWlan.status();
  final clientIp = await _clientIp(host);
  final sw = Stopwatch()..start();
  final tcp = CameraTcpClient();
  try {
    await tcp.connect(host, port);
    final token = await tcp.startSession();
    await tcp.disconnect(sendStopSession: true);
    sw.stop();
    print(
      '[$label] OK ${sw.elapsedMilliseconds}ms token=$token '
      'wlan=${wlan.connected}/${wlan.ssid} ip=$clientIp',
    );
    return _Try(
      label: label,
      ok: true,
      ms: sw.elapsedMilliseconds,
      detail: 'token=$token',
      ssid: wlan.ssid,
      clientIp: clientIp,
      wlanConnected: wlan.connected,
    );
  } catch (error) {
    sw.stop();
    await tcp.disconnect(sendStopSession: false);
    final err = '$error';
    final kind = err.contains('closed_immediately_after_accept')
        ? 'RST_IMMEDIATE'
        : (err.contains('SocketException') ? 'SOCKET' : 'OTHER');
    print(
      '[$label] FAIL ${sw.elapsedMilliseconds}ms $kind '
      'wlan=${wlan.connected}/${wlan.ssid} ip=$clientIp\n'
      '         $err',
    );
    return _Try(
      label: label,
      ok: false,
      ms: sw.elapsedMilliseconds,
      detail: '$kind $err',
      ssid: wlan.ssid,
      clientIp: clientIp,
      wlanConnected: wlan.connected,
    );
  }
}

void _summarize(String title, List<_Try> tries) {
  final ok = tries.where((t) => t.ok).length;
  final fail = tries.length - ok;
  final rst = tries
      .where((t) => t.detail.contains('RST_IMMEDIATE'))
      .length;
  print('$title: ok=$ok fail=$fail rst_immediate=$rst');
  for (final t in tries.where((t) => !t.ok)) {
    print('  ${t.label}: wlan=${t.wlanConnected}/${t.ssid} ip=${t.clientIp}');
  }
}

Future<void> _printPcState(String host, {required String tag}) async {
  final wlan = await WindowsWlan.status();
  final ip = await _clientIp(host);
  print(
    '[state:$tag] wlan.connected=${wlan.connected} ssid=${wlan.ssid ?? "(none)"} '
    'clientIp=${ip ?? "(none)"}',
  );
}

Future<String> _requireCurrentSsid() async {
  final wlan = await WindowsWlan.status();
  final ssid = wlan.ssid?.trim() ?? '';
  if (!wlan.connected || ssid.isEmpty) {
    throw StateError('Not on a Wi‑Fi SSID — connect to camera AP first');
  }
  return ssid;
}

Future<String?> _clientIp(String host) async {
  final dot = host.lastIndexOf('.');
  if (dot <= 0) return null;
  final prefix = host.substring(0, dot + 1);
  final ifaces = await NetworkInterface.list(
    includeLinkLocal: false,
    type: InternetAddressType.IPv4,
  );
  for (final iface in ifaces) {
    for (final addr in iface.addresses) {
      if (addr.address.startsWith(prefix) && addr.address != host) {
        return addr.address;
      }
    }
  }
  return null;
}

Future<void> _waitClientIp(String host, {required Duration timeout}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    if (await _clientIp(host) != null) return;
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
  print('  WARN: no client IP on camera subnet within ${timeout.inSeconds}s');
}

String _arg(List<String> args, String name, String fallback) {
  final prefix = '--$name=';
  for (final a in args) {
    if (a.startsWith(prefix)) return a.substring(prefix.length);
  }
  return fallback;
}

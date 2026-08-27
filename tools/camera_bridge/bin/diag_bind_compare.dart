/// While Wi‑Fi stays up: compare TCP bind strategies vs Test-NetConnection-style connect.
///
///   dart run bin/diag_bind_compare.dart --tries=8
import 'dart:async';
import 'dart:io';

import 'package:camera_protocol/camera_protocol_io.dart';

import '../lib/windows_wlan.dart';

Future<void> main(List<String> args) async {
  final host = _arg(args, 'host', '192.168.42.1');
  final port = int.parse(_arg(args, 'port', '7878'));
  final tries = int.parse(_arg(args, 'tries', '8'));

  final wlan = await WindowsWlan.status();
  print('wlan connected=${wlan.connected} ssid=${wlan.ssid}');
  print('clientIp=${await _clientIp(host)}');

  for (var i = 1; i <= tries; i++) {
    print('\n--- try $i/$tries ---');
    await _rawConnect(host, port, bind: true, label: 'raw+bind');
    await _rawConnect(host, port, bind: false, label: 'raw-nobind');
    await _session(host, port, label: 'protocol-client');
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

Future<void> _rawConnect(
  String host,
  int port, {
  required bool bind,
  required String label,
}) async {
  final sw = Stopwatch()..start();
  Socket? sock;
  try {
    InternetAddress? source;
    if (bind) {
      source = await _source(host);
      if (source == null) {
        print('[$label] no source IP');
        return;
      }
    }
    sock = await Socket.connect(
      host,
      port,
      sourceAddress: source,
      timeout: const Duration(seconds: 5),
    );
    // Wait briefly to see immediate peer close
    final closed = Completer<void>();
    sock.listen(
      (_) {},
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
      onError: (_) {
        if (!closed.isCompleted) closed.complete();
      },
      cancelOnError: true,
    );
    final result = await Future.any<String>([
      closed.future.then((_) => 'PEER_CLOSED'),
      Future<void>.delayed(const Duration(milliseconds: 800)).then((_) => 'STILL_OPEN'),
    ]);
    sw.stop();
    print(
      '[$label] $result ${sw.elapsedMilliseconds}ms '
      'local=${sock.address.address}:${sock.port} '
      'peer=${sock.remoteAddress.address}:${sock.remotePort} '
      'bind=${source?.address ?? "default"}',
    );
  } catch (e) {
    sw.stop();
    print('[$label] FAIL ${sw.elapsedMilliseconds}ms $e');
  } finally {
    try {
      await sock?.close();
    } catch (_) {}
  }
}

Future<void> _session(String host, int port, {required String label}) async {
  final c = CameraTcpClient();
  final sw = Stopwatch()..start();
  try {
    await c.connect(host, port);
    final t = await c.startSession();
    await c.disconnect(sendStopSession: true);
    sw.stop();
    print('[$label] OK ${sw.elapsedMilliseconds}ms token=$t');
  } catch (e) {
    sw.stop();
    await c.disconnect(sendStopSession: false);
    print('[$label] FAIL ${sw.elapsedMilliseconds}ms $e');
  }
}

Future<InternetAddress?> _source(String host) async {
  final ip = await _clientIp(host);
  if (ip == null) return null;
  return InternetAddress(ip);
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

String _arg(List<String> args, String name, String fallback) {
  final p = '--$name=';
  for (final a in args) {
    if (a.startsWith(p)) return a.substring(p.length);
  }
  return fallback;
}

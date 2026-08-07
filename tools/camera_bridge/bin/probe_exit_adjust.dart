import 'dart:convert';
import 'dart:io';

import 'package:camera_bridge/bridge_config.dart';
import 'package:camera_bridge/camera_tcp_client.dart';

/// Minimal wire probe — no Flutter / MediaMTX.
///
/// Usage (from tools/camera_bridge):
///   dart run bin/probe_exit_adjust.dart
///   dart run bin/probe_exit_adjust.dart --with-left
///
/// Prints exact UTF-8 hex for Exit_Adjust so it can be compared with the
/// working App capture.
Future<void> main(List<String> args) async {
  final withLeft = args.contains('--with-left');
  final client = CameraTcpClient();

  stdout.writeln('Connecting ${BridgeConfig.commandIp}:${BridgeConfig.commandPort}…');
  await client.connect(BridgeConfig.commandIp, BridgeConfig.commandPort);
  final token = await client.startSession();
  stdout.writeln('token=$token');

  if (withLeft) {
    stdout.writeln('--- Adjust:Left ---');
    await client.sendWindowAdjust('Adjust:Left');
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  // Explicit payload mirror (what sendCommand builds).
  final command = <String, dynamic>{
    'token': token,
    'msg_id': BridgeConfig.windowAdjustMsgId,
    'param': 'Exit_Adjust:',
  };
  final payload = '${jsonEncode(command)}\n';
  final bytes = utf8.encode(payload);
  stdout.writeln('--- Exit_Adjust: reference ---');
  stdout.writeln(payload.trimRight());
  stdout.writeln(
    'hex: ${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ')}',
  );
  stdout.writeln(
    'ascii codes: ${bytes.map((b) => b.toString()).join(',')}',
  );

  stdout.writeln('--- Exit_Adjust: send ---');
  final response = await client.sendWindowAdjust('Exit_Adjust:');
  stdout.writeln('response: $response');

  await client.disconnect(sendStopSession: true);
  stdout.writeln('done');
}

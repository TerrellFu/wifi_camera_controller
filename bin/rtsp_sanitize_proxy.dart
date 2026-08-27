import 'dart:async';
import 'dart:io';

import 'package:wifi_camera_controller/video/rtsp_sanitize_proxy.dart';

/// Loopback RTSP filter in front of MediaMTX.
///
/// Usage (repo root):
///   dart run bin/rtsp_sanitize_proxy.dart --url-file path [rtsp://camera/live]
Future<void> main(List<String> args) async {
  var camera = 'rtsp://192.168.42.1/live';
  String? urlFile;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--url-file' && i + 1 < args.length) {
      urlFile = args[++i];
    } else if (!arg.startsWith('-')) {
      camera = arg;
    }
  }

  final proxy = createRtspSanitizeProxy();
  final url = await proxy.start(camera);
  if (urlFile != null) {
    File(urlFile).writeAsStringSync('$url\n');
  }
  stdout.writeln('RTSP sanitize proxy listening on $url');
  stdout.writeln('Upstream $camera');
  stdout.writeln('Forwards GET_PARAMETER; dropped client RTCP is logged here.');
  await Completer<void>().future;
}

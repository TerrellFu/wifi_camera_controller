import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../config/video_config.dart';

/// Embeds local WHEP player (Media Bridge :8090/live) inside Web Phone Shell.
Widget buildWebRtcPlayerView({
  String streamUrl = VideoConfig.webStreamUrl,
}) {
  return WebRtcPlayerHost(streamUrl: streamUrl);
}

/// Cached iframe host — survives parent rebuilds without restarting WebRTC.
class WebRtcPlayerHost extends StatefulWidget {
  const WebRtcPlayerHost({
    super.key,
    this.streamUrl = VideoConfig.webStreamUrl,
  });

  final String streamUrl;

  @override
  State<WebRtcPlayerHost> createState() => _WebRtcPlayerHostState();
}

class _WebRtcPlayerHostState extends State<WebRtcPlayerHost> {
  late final Widget _view;
  web.HTMLIFrameElement? _iframe;

  @override
  void initState() {
    super.initState();
    // Bust HTML cache when player.html is updated; keep stable per State.
    final url = '${widget.streamUrl}'
        '${widget.streamUrl.contains('?') ? '&' : '?'}v=6';
    _view = HtmlElementView.fromTagName(
      tagName: 'iframe',
      onElementCreated: (Object element) {
        final iframe = element as web.HTMLIFrameElement;
        _iframe = iframe;
        iframe.src = url;
        iframe.allow = 'autoplay; fullscreen; camera; microphone';
        iframe.setAttribute('allowfullscreen', 'true');
        iframe.setAttribute(
          'sandbox',
          'allow-scripts allow-same-origin allow-presentation',
        );
        // Critical on Flutter Web: platform-view iframes sit above Flutter
        // widgets and steal clicks. Preview is view-only — let taps pass through
        // to REC / Back overlays.
        iframe.style
          ..setProperty('border', 'none')
          ..setProperty('width', '100%')
          ..setProperty('height', '100%')
          ..setProperty('display', 'block')
          ..setProperty('background-color', '#0A0E14')
          ..setProperty('pointer-events', 'none');
      },
    );
  }

  @override
  void dispose() {
    // Defer WHEP teardown so Navigator.pop is not blocked on the sync path.
    final iframe = _iframe;
    _iframe = null;
    if (iframe != null) {
      scheduleMicrotask(() {
        try {
          iframe.src = 'about:blank';
        } catch (_) {}
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _view;
}

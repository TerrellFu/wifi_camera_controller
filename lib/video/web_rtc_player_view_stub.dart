import 'package:flutter/widgets.dart';

/// Non-web stub — WebRTC iframe is Chrome-only.
Widget buildWebRtcPlayerView({String streamUrl = ''}) {
  return const SizedBox.expand();
}

/// Non-web stub matching the web [WebRtcPlayerHost] export.
class WebRtcPlayerHost extends StatelessWidget {
  const WebRtcPlayerHost({super.key, this.streamUrl = ''});

  final String streamUrl;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

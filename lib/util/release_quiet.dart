import 'dart:async';

import 'package:flutter/foundation.dart';

/// Release builds: silence [print] and [debugPrint] (logcat stays clean).
void installReleaseQuietLogging() {
  if (!kReleaseMode) return;
  debugPrint = (String? message, {int? wrapWidth}) {};
}

Future<void> runReleaseQuiet(Future<void> Function() body) async {
  if (!kReleaseMode) {
    await body();
    return;
  }
  await runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      print: (_, __, ___, ____) {},
    ),
  );
}

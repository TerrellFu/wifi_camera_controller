/// Picks Bridge (web) vs on-device TCP (io) without pulling `dart:io` into web.
library;

export 'configure_control_plane_web.dart'
    if (dart.library.io) 'configure_control_plane_io.dart';

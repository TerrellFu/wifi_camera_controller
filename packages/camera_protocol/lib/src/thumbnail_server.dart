import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'camera_protocol_config.dart';

/// Accepts one JPEG push at a time from Camera-X1 on [CameraProtocolConfig.thumbnailPort].
class ThumbnailServer {
  ServerSocket? _server;
  Completer<Socket>? _waiter;

  bool get isRunning => _server != null;

  Future<void> start({InternetAddress? bindAddress}) async {
    if (_server != null) return;
    final address = bindAddress ?? await _preferCameraLanAddress();
    _server = await ServerSocket.bind(
      address,
      CameraProtocolConfig.thumbnailPort,
    );
    print(
      'Thumbnail server listening on '
      '${_server!.address.address}:${CameraProtocolConfig.thumbnailPort}',
    );    _server!.listen(
      (socket) {
        final waiter = _waiter;
        if (waiter != null && !waiter.isCompleted) {
          _waiter = null;
          waiter.complete(socket);
        } else {
          print(
            'Thumbnail: unexpected connection from '
            '${socket.remoteAddress.address} — drop',
          );
          socket.destroy();
        }
      },
      onError: (Object error) {
        print('Thumbnail server error: $error');
      },
    );
  }

  /// Prefer 192.168.42.x so the camera's peer address matches the listen IP.
  Future<InternetAddress> _preferCameraLanAddress() async {
    try {
      final interfaces = await NetworkInterface.list(includeLinkLocal: true);
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4 &&
              addr.address.startsWith('192.168.42.') &&
              addr.address != CameraProtocolConfig.commandIp) {
            print('Thumbnail bind prefer ${addr.address} (${iface.name})');
            return addr;
          }
        }
      }
    } catch (error) {
      print('Thumbnail bind resolve failed: $error');
    }
    return InternetAddress.anyIPv4;
  }

  Future<void> stop() async {
    cancelWait();
    await _server?.close();
    _server = null;
  }

  /// Arm before sending msg_id 1025.
  Future<Socket> waitForClient({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    await start();
    final waiter = Completer<Socket>();
    _waiter = waiter;
    try {
      return await waiter.future.timeout(timeout);
    } on TimeoutException {
      if (identical(_waiter, waiter)) _waiter = null;
      // Late accept after timeout still completes [waiter] — destroy that FD.
      unawaited(
        waiter.future.then(
          (socket) {
            try {
              socket.destroy();
            } catch (_) {}
          },
          onError: (_) {},
        ),
      );
      throw TimeoutException(
        'No thumbnail TCP connect on :${CameraProtocolConfig.thumbnailPort}',
        timeout,
      );
    }
  }

  /// Drop a pending waiter (e.g. after failed 1025) so the next thumb can arm.
  void cancelWait() {
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(StateError('thumbnail wait cancelled'));
    }
  }

  Future<Uint8List> readJpeg(
    Socket socket, {
    required int expectedSize,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final builder = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(timeout);
    StreamSubscription<List<int>>? subscription;
    try {
      subscription = socket.listen(
        builder.add,
        onError: (_) {},
        cancelOnError: true,
      );

      while (DateTime.now().isBefore(deadline)) {
        if (expectedSize > 0 && builder.length >= expectedSize) break;
        if (expectedSize <= 0 && builder.length >= 4) {
          final peek = builder.toBytes();
          for (var i = 0; i < peek.length - 1; i++) {
            if (peek[i] == 0xff && peek[i + 1] == 0xd9) {
              return Uint8List.fromList(peek.sublist(0, i + 2));
            }
          }
        }
        // Idle wait — must not only check deadline when bytes arrive.
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } finally {
      await subscription?.cancel();
      try {
        socket.destroy();
      } catch (_) {}
    }

    final bytes = builder.takeBytes();
    if (expectedSize > 0 && bytes.length >= expectedSize) {
      return Uint8List.fromList(bytes.sublist(0, expectedSize));
    }
    if (bytes.length >= 2 && bytes[0] == 0xff && bytes[1] == 0xd8) {
      return bytes;
    }
    throw StateError(
      'Thumbnail payload incomplete: got ${bytes.length} bytes, '
      'expected $expectedSize',
    );
  }
}

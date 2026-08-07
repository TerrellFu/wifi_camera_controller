import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/services/mock_video_stream_service.dart';
import 'package:wifi_camera_controller/state/record_manager.dart';
import 'package:wifi_camera_controller/state/record_state.dart';
import 'package:wifi_camera_controller/state/video_stream_state.dart';

void main() {
  test('MockVideoStreamService emits connecting → buffering → playing', () async {
    final service = MockVideoStreamService();
    final seen = <VideoStreamState>[];
    final sub = service.stateUpdates!.listen(seen.add);

    final future = service.start();
    await future;
    await Future<void>.delayed(Duration.zero);

    expect(seen, [
      VideoStreamState.connecting,
      VideoStreamState.buffering,
      VideoStreamState.playing,
    ]);
    expect(service.isPlaying, isTrue);

    await service.stop();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    expect(seen.last, VideoStreamState.idle);
    expect(service.isPlaying, isFalse);

    await sub.cancel();
    service.dispose();
  }, timeout: const Timeout(Duration(seconds: 15)));

  test('RecordManager starts timer and stops', () async {
    final record = RecordManager();
    await record.startRecord();
    expect(record.state, RecordState.recording);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(record.elapsed.inSeconds, greaterThanOrEqualTo(1));
    await record.stopRecord();
    expect(record.state, RecordState.stopped);
    record.dispose();
  });
}

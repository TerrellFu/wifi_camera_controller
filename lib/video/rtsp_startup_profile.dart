/// Startup / initial-latency profiling (separate from drift diagnostics).
///
/// Must stay free of `package:flutter` — Media Bridge runs this via
/// `dart run bin/rtsp_sanitize_proxy.dart` (no dart:ui).
const kRtspStartupProfile = !bool.fromEnvironment('dart.vm.product');

void rtspStartupLog(String message) {
  if (!kRtspStartupProfile) return;
  // ignore: avoid_print
  print(message);
}

/// Wall-clock milestones for one RTSP preview open (adapter + proxy).
class RtspStartupProfile {
  RtspStartupProfile() {
    _sw.start();
    _record('session.start');
  }

  final Stopwatch _sw = Stopwatch();
  final List<String> _order = <String>[];
  final Map<String, int> _marks = <String, int>{};
  var _summarized = false;

  void mark(String label) => _record(label);

  void summarize({String? trigger}) {
    if (_summarized || _order.isEmpty) return;
    _summarized = true;
    final total = _marks[_order.last] ?? _sw.elapsedMilliseconds;
    final lines = <String>[
      'RTSP profile summary${trigger != null ? ' ($trigger)' : ''}: '
          'total=${total}ms',
    ];
    for (var i = 0; i < _order.length; i++) {
      final label = _order[i];
      final ms = _marks[label] ?? 0;
      final prev = i > 0 ? (_marks[_order[i - 1]] ?? 0) : 0;
      lines.add('  $label: +${ms}ms (Δ${ms - prev}ms)');
    }
    rtspStartupLog(lines.join('\n'));
  }

  void _record(String label) {
    if (_summarized || _marks.containsKey(label)) return;
    final ms = _sw.elapsedMilliseconds;
    _marks[label] = ms;
    _order.add(label);
    final prev = _order.length > 1 ? (_marks[_order[_order.length - 2]] ?? 0) : 0;
    rtspStartupLog('RTSP profile: $label +${ms}ms (Δ${ms - prev}ms)');
  }
}

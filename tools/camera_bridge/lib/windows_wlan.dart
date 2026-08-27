import 'dart:io';

/// Windows WLAN helpers via `netsh` (SSID must already exist as a saved profile).
class WindowsWlan {
  WindowsWlan._();

  /// Current interface: ssid + connected flag.
  static Future<({String? ssid, bool connected, String raw})> status() async {
    if (!Platform.isWindows) {
      return (ssid: null, connected: false, raw: 'not Windows');
    }
    try {
      final result = await Process.run(
        'netsh',
        ['wlan', 'show', 'interfaces'],
        runInShell: true,
      );
      final out = '${result.stdout}\n${result.stderr}';
      final ssid = _parseField(out, const ['SSID', 'SSID']);
      // Prefer "State" / "状态" connected.
      final state = (_parseField(out, const ['State', '状态']) ?? '')
          .toLowerCase();
      final disconnected = state.contains('disconnected') ||
          state.contains('断开') ||
          state.contains('未连接');
      final connectedFlag = !disconnected &&
          (state.contains('connected') ||
              state.contains('已连接') ||
              state.isEmpty);
      // netsh prints SSID line and also "BSSID" — parser must not take BSSID.
      final cleanSsid = ssid == null || ssid.isEmpty || _looksLikeBssid(ssid)
          ? null
          : ssid;
      return (
        ssid: cleanSsid,
        connected: connectedFlag && cleanSsid != null,
        raw: out,
      );
    } catch (error) {
      return (ssid: null, connected: false, raw: '$error');
    }
  }

  /// Disconnect all WLAN interfaces (does not forget profiles).
  static Future<({bool ok, String message})> disconnect() async {
    if (!Platform.isWindows) {
      return (ok: false, message: 'Wi‑Fi disconnect is only supported on Windows');
    }
    try {
      final result = await Process.run(
        'netsh',
        ['wlan', 'disconnect'],
        runInShell: true,
      );
      final out = '${result.stdout}\n${result.stderr}'.trim();
      final ok = result.exitCode == 0;
      return (
        ok: ok,
        message: out.isEmpty
            ? (ok ? 'disconnect requested' : 'netsh failed')
            : out,
      );
    } catch (error) {
      return (ok: false, message: '$error');
    }
  }

  /// Connect to a saved WLAN profile (profile name usually == SSID).
  static Future<({bool ok, String message})> connectProfile(String ssid) async {
    final name = ssid.trim();
    if (name.isEmpty) {
      return (ok: false, message: 'SSID is empty');
    }
    if (!Platform.isWindows) {
      return (ok: false, message: 'Wi‑Fi reconnect is only supported on Windows');
    }
    try {
      final result = await Process.run(
        'netsh',
        ['wlan', 'connect', 'name=$name', 'ssid=$name'],
        runInShell: true,
      );
      final out = '${result.stdout}\n${result.stderr}'.trim();
      final ok = result.exitCode == 0;
      return (
        ok: ok,
        message: out.isEmpty
            ? (ok ? 'connect requested' : 'netsh failed')
            : out,
      );
    } catch (error) {
      return (ok: false, message: '$error');
    }
  }

  /// Poll until [wantSsid] is current, or [timeout].
  static Future<bool> waitForSsid(
    String wantSsid, {
    Duration timeout = const Duration(seconds: 20),
    Duration step = const Duration(milliseconds: 500),
  }) async {
    final want = wantSsid.trim().toLowerCase();
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      final st = await status();
      final have = (st.ssid ?? '').trim().toLowerCase();
      if (st.connected && have == want) return true;
      await Future<void>.delayed(step);
    }
    return false;
  }

  static bool _looksLikeBssid(String value) {
    //  aa:bb:cc:dd:ee:ff
    final colons = ':'.allMatches(value).length;
    return colons >= 5;
  }

  static String? _parseField(String text, List<String> keys) {
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      // Skip BSSID lines when looking for SSID.
      if (trimmed.toUpperCase().startsWith('BSSID')) continue;
      for (final key in keys) {
        // "SSID : Foo" or "SSID                   : Foo"
        final re = RegExp(
          '^${RegExp.escape(key)}\\s*:\\s*(.*)\$',
          caseSensitive: false,
        );
        final m = re.firstMatch(trimmed);
        if (m != null) {
          final v = (m.group(1) ?? '').trim();
          if (v.isNotEmpty) return v;
        }
      }
    }
    return null;
  }
}

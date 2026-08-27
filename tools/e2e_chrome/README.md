# Chrome Phone Shell E2E (manual-equivalent)

Drives the **real** Flutter Chrome Phone Shell you can watch — same path as
hand testing (Camera Bridge + Media Bridge + WebRTC).

## Record enter/exit timing

From repo root:

```text
e2e_record.cmd
e2e_record.cmd 10
```

## Wi‑Fi drop / reconnect (UI-linked)

Each round: Connect UI (Wi‑Fi + START_SESSION) → `netsh wlan disconnect` →
wait Bridge session lost + Home not Connected → rejoin camera AP → Connect again.

```text
e2e_wifi_drop.cmd
e2e_wifi_drop.cmd 20
```

Requires a saved Windows WLAN profile for the camera AP and Bridge `known` SSID
(Connect once successfully first). Env: `ITERS`, `SESSION_LOST_TIMEOUT_MS`,
`WIFI_REJOIN_TIMEOUT_MS`, `CONNECT_TIMEOUT_MS`.

## Playback lifecycle (UI-linked)

Full flow × 10 outer rounds (each screen holds **3 seconds**):

1. Home → Connect → Disconnect → wait **2s** → Connect → Home  
2. Playback → clear all videos  
3. Record: `POST /camera/clock` oldest→newest (**10** days ago first, then …, then base) × N clips each  
4. Playback: random download / play × **10**  
5. Random bulk delete **20**, verify count  
6. One-by-one delete, verify list shrinks  
7. Clear again → Home  

**Smoke (short):**

```text
e2e_playback_lifecycle.cmd smoke
```

**Full suite (very long — hours):**

```text
e2e_playback_lifecycle.cmd
```

Env overrides: `OUTER_ROUNDS`, `DATES`, `VIDEOS_PER_DATE`, `HOLD_MS`,
`TAP_HOLD_MS` (default 300 — toolbar/dialog down→up; keep under 500ms),
`SELECT_HOLD_MS` (default 50 — list/grid select; longer loses to ScrollView),
`POST_TAP_MS` (default 500 — pause after each release so actions are easy to follow),
`SHELL_WINDOW_W`/`SHELL_WINDOW_H` (default 480×980 outer Chrome window; same for
fr.cmd and E2E; page content follows the window so Phone Shell is not clipped),
`RECORD_MS`, `DISCONNECT_WAIT_MS` (default 2000), `PLAY_SAMPLES`,
`BULK_DELETE`, `SMOKE=1`.

Requires restarted Camera Bridge (`POST /camera/clock`, delete = `1281` only).

## One command (record timing)

From repo root:

```text
e2e_record.cmd
e2e_record.cmd 10
```

Opens a Flutter console + Chrome Phone Shell, then runs Connect → Record
enter/exit timings.

- **This** window: `Ctrl+C` to abort  
- **Flutter** window: `q` to quit Flutter  

## Notes

| Symptom | Meaning |
|--|--|
| PowerShell ignores `q` | That window is the orchestrator; use Ctrl+C |
| Chrome says “controlled by automated test software” | Normal for Puppeteer; the banner alone is not a hang |
| Blank page after banner (old bug) | Debug web-server waits for DWDS; script now calls `$dartRunMain` |
| No Chrome yet | Wait for compile in the Flutter console (can take 1–2 min) |
| App already on `:7357` | Reuses it; or `run_record_timing.ps1 -SkipFlutterLaunch` |

Reuse existing Flutter:

```powershell
powershell -File tools\e2e_chrome\run_record_timing.ps1 -Iters 3 -SkipFlutterLaunch
```

Startup:
1. Open Phone Shell and check Home connection status  
2. If **not** Connected → Connect page → Connect → Back to Home  
3. Hold Home **5s**, then start Record rounds  

Each round: enter Record → wait until preview ready → **hold 5s** → Back → **hold Home 5s**.  

Teardown: Connect page → **Disconnect** → Back to Home (so the next run starts disconnected).  

Override holds with env `HOLD_AFTER_PREVIEW_MS` / `HOLD_AFTER_HOME_MS` (milliseconds).

## vs VM mock test

`flutter test test/e2e/...` does **not** open Chrome. Use this folder for
manual-equivalent Phone Shell runs.

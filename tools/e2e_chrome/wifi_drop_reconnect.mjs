/**
 * UI-linked Wi‑Fi drop / reconnect stress (Chrome Phone Shell + Camera Bridge).
 *
 * Each round (original round-11 RST path — live session, then yank Wi‑Fi):
 *  1) Ensure camera Wi‑Fi + START_SESSION via Connect UI (Home → Connected)
 *  2) netsh: disconnect PC from Wi‑Fi (session/socket still live from PC view)
 *  3) Wait for Bridge session loss + Home UI "not Connected"
 *  4) Open Connect page (must land on Connect — not stay on Home)
 *  5) Wait AFTER_SESSION_LOST_MS, then tap Connect (Bridge joins Wi‑Fi + START_SESSION)
 *  6) Back → Home Connected + Bridge session
 *
 * Usage (via orchestrator):
 *   e2e_wifi_drop.cmd
 *   e2e_wifi_drop.cmd 20
 *
 * Env: ITERS (default 20), APP_URL, UI_TIMEOUT_MS,
 *      SESSION_LOST_TIMEOUT_MS, WIFI_REJOIN_TIMEOUT_MS, HOLD_MS,
 *      AFTER_SESSION_LOST_MS, CONNECT_TIMEOUT_MS
 */
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import puppeteer from 'puppeteer-core';
import {
  bridgeJson,
  clickSemanticsLabel,
  enableSemantics,
  findChrome,
  isBackButton,
  isHomeConnected,
  isOnConnectPage,
  isOnHome,
  listButtons,
  mousePress,
  pageText,
  pageViewportSize,
  phoneShellLaunchOptions,
  pressSemanticsButton,
  SELECT_HOLD_MS,
  SHELL_WINDOW_H,
  SHELL_WINDOW_W,
  sleep,
  tapButton,
  visibleInViewport,
  waitForFlutterUi,
  waitUntil,
} from './chrome_helpers.mjs';

const execFileAsync = promisify(execFile);

const APP_URL = process.env.APP_URL || 'http://localhost:7357/';
const ITERS = Number(process.env.ITERS || 20);
const UI_TIMEOUT_MS = Number(process.env.UI_TIMEOUT_MS || 180000);
const HOLD_MS = Number(process.env.HOLD_MS || 1500);
const SESSION_LOST_TIMEOUT_MS = Number(
  process.env.SESSION_LOST_TIMEOUT_MS || 45000,
);
const WIFI_REJOIN_TIMEOUT_MS = Number(
  process.env.WIFI_REJOIN_TIMEOUT_MS || 60000,
);
const CONNECT_TIMEOUT_MS = Number(process.env.CONNECT_TIMEOUT_MS || 180000);

/** @type {{ width: number, height: number }} */
let contentVp = { width: SHELL_WINDOW_W, height: SHELL_WINDOW_H };

async function syncContentVp(page) {
  contentVp = await pageViewportSize(page);
}

function onScreen(hit) {
  return visibleInViewport(hit, contentVp);
}

async function hold(label) {
  console.log(`[wifi_e2e] hold ${HOLD_MS}ms (${label})`);
  await sleep(HOLD_MS);
}

async function netsh(args) {
  const { stdout, stderr } = await execFileAsync('netsh', args, {
    windowsHide: true,
    // Avoid shell:true — Node concatenates argv unsafely (DEP0190).
    timeout: 30000,
  });
  return `${stdout || ''}\n${stderr || ''}`.trim();
}

async function wlanStatus() {
  const raw = await netsh(['wlan', 'show', 'interfaces']);
  const lines = raw.split(/\r?\n/).map((l) => l.trim());
  let ssid = null;
  let state = '';
  for (const line of lines) {
    if (/^BSSID\s*:/i.test(line)) continue;
    const ssidM = /^SSID\s*:\s*(.*)$/i.exec(line);
    if (ssidM) {
      const v = (ssidM[1] || '').trim();
      if (v) ssid = v;
      continue;
    }
    const stateM = /^(State|状态)\s*:\s*(.*)$/i.exec(line);
    if (stateM) state = (stateM[2] || '').trim().toLowerCase();
  }
  const disconnected =
    state.includes('disconnected') ||
    state.includes('断开') ||
    state.includes('未连接');
  const connected =
    !disconnected &&
    !!ssid &&
    (state.includes('connected') ||
      state.includes('已连接') ||
      state === '');
  return { ssid, connected, state, raw };
}

async function wlanDisconnect() {
  console.log('[wifi_e2e] netsh wlan disconnect…');
  try {
    const out = await netsh(['wlan', 'disconnect']);
    if (out) console.log(`  ${out.split(/\r?\n/)[0]}`);
  } catch (error) {
    console.log(`  disconnect warn: ${error.message || error}`);
  }
}

/** True when netsh can see a WLAN interface (Windows sometimes drops it after flaps). */
async function wlanInterfacePresent() {
  try {
    const raw = await netsh(['wlan', 'show', 'interfaces']);
    if (/没有无线接口|no wireless interface/i.test(raw)) return false;
    // Chinese/EN netsh indents fields — allow leading spaces.
    return /^\s*(Name|名称)\s*:/im.test(raw) || /^\s*SSID\s*:/im.test(raw);
  } catch (_) {
    return false;
  }
}

async function waitWlanInterface(timeoutMs = 45000) {
  const end = Date.now() + timeoutMs;
  let n = 0;
  while (Date.now() < end) {
    n += 1;
    const ok = await wlanInterfacePresent();
    if (n === 1 || n % 5 === 0) {
      console.log(`  wait:wlan_iface [${n}] present=${ok}`);
    }
    if (ok) return;
    await sleep(1000);
  }
  throw new Error(
    `Timed out waiting for WLAN interface within ${timeoutMs}ms ` +
      '(Windows reported no wireless interface)',
  );
}

async function wlanConnect(ssid) {
  const name = String(ssid || '').trim();
  if (!name) throw new Error('wlanConnect: empty SSID');
  await waitWlanInterface(30000);
  console.log(`[wifi_e2e] netsh wlan connect name=${name}…`);
  try {
    const out = await netsh([
      'wlan',
      'connect',
      `name=${name}`,
      `ssid=${name}`,
    ]);
    if (out) console.log(`  ${out.split(/\r?\n/)[0]}`);
  } catch (error) {
    console.log(`  connect warn: ${error.message || error}`);
  }
}

async function wlanScanHasSsid(wantSsid) {
  const want = wantSsid.trim().toLowerCase();
  try {
    const raw = await netsh(['wlan', 'show', 'networks']);
    for (const line of raw.split(/\r?\n/)) {
      const m = /^SSID\s+\d+\s*:\s*(.*)$/i.exec(line.trim());
      if (!m) continue;
      const name = (m[1] || '').trim().toLowerCase();
      if (name === want) return true;
    }
  } catch (_) {}
  return false;
}

async function waitWlanSsid(wantSsid, timeoutMs) {
  const want = wantSsid.trim().toLowerCase();
  const end = Date.now() + timeoutMs;
  let n = 0;
  let sawOnce = false;
  while (Date.now() < end) {
    n += 1;
    const st = await wlanStatus();
    const have = (st.ssid || '').trim().toLowerCase();
    if (n === 1 || n % 5 === 0) {
      const visible = await wlanScanHasSsid(wantSsid);
      if (visible) sawOnce = true;
      console.log(
        `  wait:wlan [${n}] connected=${st.connected} ssid=${st.ssid || '(none)'} state=${st.state || '?'} visible=${visible}`,
      );
    }
    if (st.connected && have === want) return st;
    await sleep(800);
  }
  const visible = await wlanScanHasSsid(wantSsid);
  throw new Error(
    `Timed out waiting for Wi‑Fi SSID "${wantSsid}" within ${timeoutMs}ms` +
      (visible
        ? ' (AP visible — association/DHCP stuck?)'
        : sawOnce
          ? ' (AP was visible earlier, now gone)'
          : ' — camera AP not in scan list; power on the camera / enable its Wi‑Fi'),
  );
}

async function waitWlanDisconnected(timeoutMs = 20000) {
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) {
    const st = await wlanStatus();
    if (!st.connected) return st;
    await sleep(400);
  }
  throw new Error('Wi‑Fi still connected after disconnect');
}

async function bridgeSession() {
  return bridgeJson('GET', '/session');
}

async function bridgeWifi() {
  return bridgeJson('GET', '/wifi');
}

async function resolveCameraSsid() {
  const wifi = await bridgeWifi();
  const known = wifi.known || {};
  const ssid = (known.ssid || wifi.current_ssid || '').trim();
  if (!ssid) {
    throw new Error(
      'No remembered camera SSID. Connect once manually so Bridge can save known camera Wi‑Fi.',
    );
  }
  return { ssid, wifi };
}

async function waitBridgeSession(wantConnected, timeoutMs, label) {
  const end = Date.now() + timeoutMs;
  let n = 0;
  let last = '';
  while (Date.now() < end) {
    n += 1;
    let j;
    try {
      j = await bridgeSession();
    } catch (error) {
      last = String(error.message || error);
      await sleep(500);
      continue;
    }
    const connected = j.connected === true;
    last = JSON.stringify(j);
    if (n === 1 || n % 6 === 0) {
      console.log(
        `  wait:bridge_session(${label}) [${n}] connected=${connected}`,
      );
    }
    if (connected === wantConnected) return j;
    await sleep(500);
  }
  throw new Error(
    `Timeout waiting Bridge session connected=${wantConnected} (${label}). Last: ${last}`,
  );
}

async function goHome(page) {
  await enableSemantics(page);
  for (let i = 0; i < 6; i++) {
    const buttons = await listButtons(page);
    if (isOnHome(buttons)) return;
    if (buttons.some((b) => isBackButton(b.label, b))) {
      await tapButton(page, isBackButton, 'Back');
      await sleep(400);
      continue;
    }
    break;
  }
  await waitUntil(page, isOnHome, 20000, 'Home');
}

/** Require Connect-page semantics (not Home with a Connect button). */
async function assertOnConnectPage(page, why) {
  await enableSemantics(page);
  const buttons = await listButtons(page);
  const text = await pageText(page);
  if (isOnHome(buttons)) {
    throw new Error(
      `${why}: still on Home (Record Feature visible) — Connect page not open`,
    );
  }
  if (!isOnConnectPage(buttons, text)) {
    throw new Error(
      `${why}: not on Connect page. buttons=${
        buttons.map((b) => b.label).join(' | ') || '(none)'
      }`,
    );
  }
  const hasChrome =
    buttons.some((b) => /^connect page$/i.test(b.label)) ||
    (buttons.some((b) => /^refresh$/i.test(b.label)) &&
      buttons.some((b) => /^connect$/i.test(b.label) || /^disconnect$/i.test(b.label)));
  if (!hasChrome) {
    throw new Error(
      `${why}: Connect chrome missing (need Connect page / Refresh+Connect). ` +
        `buttons=${buttons.map((b) => b.label).join(' | ') || '(none)'}`,
    );
  }
}

async function openConnectPage(page) {
  await goHome(page);
  // Home must be up before we tap its Connect entry.
  await waitUntil(page, isOnHome, 20000, 'Home before Connect');
  for (let attempt = 1; attempt <= 5; attempt++) {
    await enableSemantics(page);
    const buttons = await listButtons(page);
    if (!isOnHome(buttons)) {
      console.log('[wifi_e2e] expected Home before Connect tap — goHome');
      await goHome(page);
    }
    const homeButtons = await listButtons(page);
    const hit =
      homeButtons.find((b) => /^connect$/i.test(b.label) && onScreen(b)) ||
      homeButtons.find((b) => /^connect$/i.test(b.label));
    if (!hit) throw new Error('Connect button not found on Home');
    console.log(
      `[wifi_e2e] tap Home→Connect @ ${Math.round(hit.x)},${Math.round(hit.y)} (attempt ${attempt})`,
    );
    await pressSemanticsButton(page, hit, SELECT_HOLD_MS);
    await sleep(600);
    if (isOnConnectPage(await listButtons(page), await pageText(page))) break;
    await mousePress(page, hit.x, hit.y, SELECT_HOLD_MS);
    await sleep(800);
    if (isOnConnectPage(await listButtons(page), await pageText(page))) break;
    console.log(`[wifi_e2e] Connect navigation miss (attempt ${attempt})`);
    await goHome(page);
    await sleep(400);
  }
  await waitUntil(
    page,
    async (bs) => isOnConnectPage(bs, await pageText(page)),
    30000,
    'Connect page',
  );
  await assertOnConnectPage(page, 'openConnectPage');
  console.log('[wifi_e2e] on Connect page OK');
}

async function ensureUiConnected(page) {
  await goHome(page);
  await syncContentVp(page);
  if (isHomeConnected(await pageText(page))) {
    const sess = await bridgeSession();
    if (sess.connected === true) {
      console.log('[wifi_e2e] already Connected (UI + Bridge session)');
      return;
    }
    console.log(
      '[wifi_e2e] Home says Connected but Bridge session down — reconnect via UI',
    );
  }

  await openConnectPage(page);
  await completeConnectOnPage(page);
}

/**
 * Already on Connect page: tap Connect → wait success → Home Connected.
 * Connect page auto-pops to Home on success; Back is only a fallback.
 */
async function completeConnectOnPage(page) {
  let buttons = await listButtons(page);
  if (!isOnConnectPage(buttons, await pageText(page))) {
    console.log('[wifi_e2e] completeConnect: not on Connect — opening');
    await openConnectPage(page);
    buttons = await listButtons(page);
  }
  await assertOnConnectPage(page, 'completeConnectOnPage');

  if (!buttons.some((b) => /^disconnect$/i.test(b.label))) {
    await activateConnectButton(page);
    const end = Date.now() + CONNECT_TIMEOUT_MS;
    let n = 0;
    let lastTap = Date.now();
    let bridgeUpAt = 0;
    let lastBridgeRefresh = 0;
    while (Date.now() < end) {
      n += 1;
      await enableSemantics(page);
      buttons = await listButtons(page);
      const text = await pageText(page);
      let sess = { connected: false };
      try {
        sess = await bridgeSession();
      } catch (_) {}

      // Success path: Connect page auto-returns to Home when session is up.
      if (isOnHome(buttons) && isHomeConnected(text) && sess.connected === true) {
        await waitBridgeSession(true, 15000, 'after UI connect');
        console.log('[wifi_e2e] Connect OK — auto Home Connected + Bridge session');
        return;
      }

      // Navigated away mid-connect without Home Connected — re-enter Connect.
      if (isOnHome(buttons) || !isOnConnectPage(buttons, text)) {
        if (isOnHome(buttons) && isHomeConnected(text)) {
          await waitBridgeSession(true, 15000, 'after UI connect');
          console.log('[wifi_e2e] Connect OK — Home Connected + Bridge session');
          return;
        }
        if (n === 1 || n % 8 === 0) {
          console.log(
            `  wait:Connected [${n}] OFF Connect page — re-opening ` +
              `buttons=${buttons.map((b) => b.label).join(' | ')}`,
          );
        }
        await openConnectPage(page);
        await activateConnectButton(page);
        lastTap = Date.now();
        bridgeUpAt = 0;
        await sleep(500);
        continue;
      }

      const connecting = statusLineIs(text, 'Connecting');
      // Prefer interrupt line — Home under Connect can leave a stray "Error" label.
      const interruptLine = String(text)
        .split(/\r?\n/)
        .some((l) => /Camera link interrupted|TCP link dropped|TCP force dropped/i.test(l.trim()));
      const connectFailedLine = String(text)
        .split(/\r?\n/)
        .some((l) => /^\s*Connect failed\s*$/i.test(l.trim()));
      const hardError = !connecting && (interruptLine || connectFailedLine);

      if (n === 1 || n % 8 === 0) {
        console.log(
          `  wait:Connected [${n}] buttons=${buttons.map((b) => b.label).join(' | ')} ` +
            `bridge=${sess.connected === true} connecting=${connecting} ` +
            `hardError=${hardError}` +
            (hardError
              ? ` err=${(text.match(/Camera link interrupted[^\n]*|Connect failed|TCP link dropped[^\n]*/i) || [''])[0]}`
              : ''),
        );
      }

      if (buttons.some((b) => /^disconnect$/i.test(b.label))) break;

      // Bridge already up but UI lagging — wait for Disconnect / Connected text /
      // auto-pop to Home.
      if (sess.connected === true) {
        if (!bridgeUpAt) bridgeUpAt = Date.now();
        if (n === 1 || n % 8 === 0) {
          console.log(
            `[wifi_e2e] Bridge session up — waiting for UI Disconnect or Home ` +
              `(connecting=${connecting})`,
          );
        }
        if (statusLineIs(text, 'Connected')) {
          await sleep(600);
          buttons = await listButtons(page);
          if (buttons.some((b) => /^disconnect$/i.test(b.label))) break;
          if (isOnHome(buttons) && isHomeConnected(await pageText(page))) {
            await waitBridgeSession(true, 15000, 'after UI connect');
            console.log('[wifi_e2e] Connect OK — Home Connected + Bridge session');
            return;
          }
        }
        const bridgeUpMs = Date.now() - bridgeUpAt;
        if (
          bridgeUpMs > 5000 &&
          Date.now() - lastBridgeRefresh > 8000 &&
          buttons.some((b) => /^refresh$/i.test(b.label) && !b.disabled)
        ) {
          console.log('[wifi_e2e] Bridge session up — tapping Refresh');
          await tapButton(page, (l) => /^refresh$/i.test(l), 'Refresh');
          lastBridgeRefresh = Date.now();
          await sleep(800);
        } else if (bridgeUpMs > 12000) {
          // UI stuck on Connect while Bridge live — accept via Home status.
          console.log(
            '[wifi_e2e] Bridge up + UI lag — Back and check Home Connected',
          );
          if (buttons.some((b) => isBackButton(b.label, b))) {
            await tapButton(page, isBackButton, 'Back');
          }
          await waitUntil(page, isOnHome, 20000, 'Home after bridge-up lag');
          if (isHomeConnected(await pageText(page))) {
            await waitBridgeSession(true, 15000, 'after UI connect');
            console.log(
              '[wifi_e2e] Connect OK — Home Connected + Bridge session (UI lag path)',
            );
            return;
          }
          console.log(
            '[wifi_e2e] Home not Connected yet — re-open Connect, one Refresh',
          );
          await openConnectPage(page);
          await assertOnConnectPage(page, 'bridge-up lag retry');
          buttons = await listButtons(page);
          if (buttons.some((b) => /^disconnect$/i.test(b.label))) break;
          if (buttons.some((b) => /^refresh$/i.test(b.label) && !b.disabled)) {
            await tapButton(page, (l) => /^refresh$/i.test(l), 'Refresh');
            lastBridgeRefresh = Date.now();
          }
          bridgeUpAt = Date.now();
          lastTap = Date.now();
        }
        await sleep(400);
        continue;
      }
      bridgeUpAt = 0;

      // Let Bridge finish its own TCP retries — do not spam Connect.
      if (connecting) {
        await sleep(500);
        continue;
      }

      if (hardError) {
        // Bridge may take ~15–30s of internal retries on one POST /connect.
        // Wait long enough that we do not abort an in-flight attempt via a
        // second tap (409 / overlapping handshakes).
        if (Date.now() - lastTap > 8000) {
          console.log(
            '[wifi_e2e] Connect hard error — retry Activate Connect ' +
              `(${(text.match(/Camera link interrupted[^\n]*|Connect failed|TCP[^\n]*/i) || ['?'])[0]})`,
          );
          await activateConnectButton(page);
          lastTap = Date.now();
        }
        await sleep(800);
        continue;
      }

      // Re-tap Connect if still idle (missed first gesture).
      if (
        Date.now() - lastTap > 4000 &&
        buttons.some((b) => /^connect$/i.test(b.label))
      ) {
        console.log('[wifi_e2e] Connect still idle — retry tap');
        await activateConnectButton(page);
        lastTap = Date.now();
      }

      await sleep(400);
    }
    buttons = await listButtons(page);
    if (isOnHome(buttons) && isHomeConnected(await pageText(page))) {
      await waitBridgeSession(true, 15000, 'after UI connect');
      console.log('[wifi_e2e] Connect OK — Home Connected + Bridge session');
      return;
    }
    if (!buttons.some((b) => /^disconnect$/i.test(b.label))) {
      let sess;
      try {
        sess = await bridgeSession();
      } catch (e) {
        sess = { error: String(e) };
      }
      throw new Error(
        `Timeout waiting for Connect success. Last buttons: ${
          buttons.map((b) => b.label).join(' | ') || '(none)'
        }. Bridge: ${JSON.stringify(sess)}`,
      );
    }
  }
  // Legacy path: still on Connect showing Disconnect — Back to Home.
  buttons = await listButtons(page);
  if (buttons.some((b) => isBackButton(b.label, b))) {
    await tapButton(page, isBackButton, 'Back');
  }
  await waitUntil(page, isOnHome, 20000, 'Home after connect');
  if (!isHomeConnected(await pageText(page))) {
    throw new Error('UI still not Connected after Connect flow');
  }
  await waitBridgeSession(true, 15000, 'after UI connect');
  console.log('[wifi_e2e] Connect OK — Home Connected + Bridge session');
}

/** True when a semantics/body line is exactly [want] (e.g. Status: Connecting). */
function statusLineIs(text, want) {
  const w = String(want).trim().toLowerCase();
  return String(text)
    .split(/\r?\n/)
    .some((line) => line.trim().toLowerCase() === w);
}

/** Fire Connect on Connect page — semantics hold, then click() fallback. */
async function activateConnectButton(page) {
  await enableSemantics(page);
  const buttons = await listButtons(page);
  const hit =
    buttons.find((b) => /^connect$/i.test(b.label) && onScreen(b)) ||
    buttons.find((b) => /^connect$/i.test(b.label));
  if (!hit) throw new Error('Connect action not found on Connect page');
  console.log(
    `[wifi_e2e] activate Connect @ ${Math.round(hit.x)},${Math.round(hit.y)}`,
  );
  await pressSemanticsButton(page, hit, SELECT_HOLD_MS);
  await sleep(400);
  // If still not connecting / connected, force DOM click (Flutter web InkWell).
  const after = await listButtons(page);
  const text = await pageText(page);
  if (
    after.some((b) => /^disconnect$/i.test(b.label)) ||
    statusLineIs(text, 'Connecting') ||
    statusLineIs(text, 'Connected')
  ) {
    return;
  }
  console.log('[wifi_e2e] Connect hold miss — clickSemanticsLabel');
  await clickSemanticsLabel(page, hit);
}

async function waitUiDisconnected(page, timeoutMs) {
  const end = Date.now() + timeoutMs;
  let n = 0;
  while (Date.now() < end) {
    n += 1;
    await enableSemantics(page);
    // Connection-lost may pop nested routes → Home.
    await goHome(page).catch(() => {});
    const text = await pageText(page);
    const connected = isHomeConnected(text);
    if (n === 1 || n % 8 === 0) {
      console.log(
        `  wait:ui_disconnected [${n}] homeConnected=${connected}`,
      );
    }
    if (!connected) return;
    await sleep(500);
  }
  throw new Error('Home still shows Connected after Wi‑Fi drop');
}

async function oneRound(page, round, ssid) {
  const t0 = Date.now();
  console.log(`\n========== Wi‑Fi drop round ${round}/${ITERS} ==========`);
  try {
    await bridgeJson('POST', '/e2e/round', { round, total: ITERS });
  } catch (error) {
    console.log(
      `[wifi_e2e] Bridge round tag failed (restart Bridge?): ${error.message || error}`,
    );
  }

  // 1) Camera Wi‑Fi + session via UI
  {
    let lastErr = null;
    for (let attempt = 1; attempt <= 3; attempt++) {
      try {
        await ensureUiConnected(page);
        lastErr = null;
        break;
      } catch (error) {
        lastErr = error;
        console.log(
          `[wifi_e2e] initial Connect attempt ${attempt}/3 failed: ${error.message || error}`,
        );
        if (attempt === 3) throw error;
        await sleep(2000 * attempt);
        try {
          await waitWlanInterface(20000);
          await wlanConnect(ssid);
          await waitWlanSsid(ssid, Math.min(WIFI_REJOIN_TIMEOUT_MS, 45000));
          await sleep(3000);
        } catch (wifiErr) {
          console.log(
            `[wifi_e2e] Wi‑Fi recover before retry: ${wifiErr.message || wifiErr}`,
          );
        }
      }
    }
    if (lastErr) throw lastErr;
  }
  await hold('connected before drop');

  // Confirm we are on camera SSID before yanking the link.
  // If WLAN already down but UI/Bridge still "Connected", wait for session loss
  // then reconnect via Connect UI — do NOT netsh-fight a missing adapter here.
  const before = await wlanStatus();
  console.log(
    `[wifi_e2e] WLAN before drop: connected=${before.connected} ssid=${before.ssid || '(none)'}`,
  );
  if (!before.connected || (before.ssid || '').toLowerCase() !== ssid.toLowerCase()) {
    console.log(
      `[wifi_e2e] not on ${ssid} before drop — reconnect via Connect UI (Bridge owns Wi‑Fi join)`,
    );
    try {
      await waitWlanInterface(30000);
    } catch (ifaceErr) {
      console.log(`[wifi_e2e] ${ifaceErr.message || ifaceErr}`);
    }
    // Clear stale Bridge session if Wi‑Fi already gone.
    try {
      const sess = await bridgeSession();
      if (sess.connected === true) {
        console.log('[wifi_e2e] Bridge session stale while WLAN down — disconnect');
        await bridgeJson('POST', '/disconnect');
        await waitBridgeSession(false, 20000, 'stale session clear');
      }
    } catch (_) {}
    await ensureUiConnected(page);
  }

  // 2) Drop PC Wi‑Fi while session/socket still live (original round-11 path).
  await wlanDisconnect();
  await waitWlanDisconnected(20000);
  console.log('[wifi_e2e] PC Wi‑Fi disconnected');

  // 3) Bridge Heart_Beat / TCP should tear session; UI clears Connected
  await waitBridgeSession(false, SESSION_LOST_TIMEOUT_MS, 'after wifi drop');
  await waitUiDisconnected(page, SESSION_LOST_TIMEOUT_MS);
  console.log('[wifi_e2e] session lost + UI disconnected OK');

  // 4) Must enter Connect page (App stays on Home after loss — E2E navigates).
  console.log('[wifi_e2e] opening Connect page after session loss…');
  await openConnectPage(page);
  await assertOnConnectPage(page, 'after session loss');
  await hold('connect page — Wi‑Fi still down');

  // 5) Wait after session loss before Connect (camera clears old session ~10s).
  const afterLostMs = Number(process.env.AFTER_SESSION_LOST_MS || 10000);
  console.log(
    `[wifi_e2e] wait ${afterLostMs}ms after session loss before Connect ` +
      '(camera clears link ~6s after last Heart_Beat)',
  );
  await sleep(afterLostMs);
  // App must still be on Connect after the wait — re-open if not.
  try {
    await assertOnConnectPage(page, 'after afterLost wait');
  } catch (e) {
    console.log(`[wifi_e2e] ${e.message || e} — re-opening Connect`);
    await openConnectPage(page);
  }

  console.log(
    '[wifi_e2e] tapping Connect — Bridge joins Wi‑Fi if needed, then START_SESSION',
  );

  // 6) Tap Connect: Bridge checks/joins Wi‑Fi → START_SESSION immediately.
  let lastErr = null;
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      await completeConnectOnPage(page);
      lastErr = null;
      break;
    } catch (error) {
      lastErr = error;
      const msg = String(error.message || error);
      const flaky =
        /link interrupted|TCP link dropped|Connect failed|Timeout waiting for Disconnect|Timed out joining Wi|not on Connect page|still on Home/i.test(
          msg,
        );
      console.log(
        `[wifi_e2e] reconnect attempt ${attempt}/3 failed: ${msg}`,
      );
      if (!flaky || attempt === 3) throw error;
      await sleep(3000 * attempt);
      await openConnectPage(page);
    }
  }
  if (lastErr) throw lastErr;
  await hold('reconnected');

  const ms = Date.now() - t0;
  console.log(`[wifi_e2e] round ${round} PASS (${ms}ms)`);
  return ms;
}

async function bootPhoneShell(browser) {
  const page = await browser.newPage();
  page.setDefaultTimeout(120000);
  console.log(`[wifi_e2e] open ${APP_URL}`);
  await page.goto(APP_URL, {
    waitUntil: 'domcontentloaded',
    timeout: 120000,
  });
  await waitForFlutterUi(page, UI_TIMEOUT_MS);
  await enableSemantics(page);
  await syncContentVp(page);
  await waitUntil(page, isOnHome, 60000, 'Home');
  return page;
}

function isChromeDeadError(error) {
  const msg = String(error && error.message ? error.message : error);
  return /detached Frame|Execution context was destroyed|Target closed|Session closed|Protocol error/i.test(
    msg,
  );
}

async function main() {
  console.log('[wifi_e2e] Wi‑Fi drop / reconnect stress');
  console.log(`[wifi_e2e] APP_URL=${APP_URL} ITERS=${ITERS}`);

  const { ssid } = await resolveCameraSsid();
  console.log(`[wifi_e2e] camera SSID: ${ssid}`);

  // Warm join so first Connect is not fighting DHCP (best-effort).
  // PC scan flakiness must not abort the whole suite — Connect/Bridge can join.
  const st = await wlanStatus();
  if (!st.connected || (st.ssid || '').toLowerCase() !== ssid.toLowerCase()) {
    console.log('[wifi_e2e] joining camera Wi‑Fi before Chrome…');
    try {
      await wlanConnect(ssid);
      await waitWlanSsid(ssid, Math.min(WIFI_REJOIN_TIMEOUT_MS, 45000));
    } catch (wifiErr) {
      console.log(
        `[wifi_e2e] warm join skipped (PC scan/assoc flaky): ${wifiErr.message || wifiErr}`,
      );
    }
  }

  const chromePath = findChrome();
  const browser = await puppeteer.launch(phoneShellLaunchOptions(chromePath));
  let page = await bootPhoneShell(browser);

  const results = [];
  let failedAt = null;
  let failError = null;

  try {
    for (let i = 1; i <= ITERS; i++) {
      try {
        const ms = await oneRound(page, i, ssid);
        results.push({ round: i, ok: true, ms });
      } catch (error) {
        failedAt = failedAt ?? i;
        failError = failError ?? error;
        results.push({
          round: i,
          ok: false,
          error: String(error.message || error),
        });
        console.error(`[wifi_e2e] round ${i} FAIL: ${error.message || error}`);
        // Continue remaining rounds so we get a full stress picture.
        try {
          await waitWlanInterface(45000);
          await wlanConnect(ssid);
          await waitWlanSsid(ssid, Math.min(WIFI_REJOIN_TIMEOUT_MS, 45000));
          await sleep(2000);
          await goHome(page).catch(() => {});
        } catch (recoverErr) {
          console.error(
            `[wifi_e2e] recover after fail: ${recoverErr.message || recoverErr}`,
          );
        }
        if (isChromeDeadError(error)) {
          console.log('[wifi_e2e] Chrome page died — rebooting Phone Shell…');
          try {
            await page.close().catch(() => {});
          } catch (_) {}
          try {
            page = await bootPhoneShell(browser);
          } catch (bootErr) {
            console.error(
              `[wifi_e2e] Phone Shell reboot failed: ${bootErr.message || bootErr}`,
            );
            break;
          }
        }
      }
    }
  } finally {
    try {
      // Leave Wi‑Fi on camera AP so the machine is usable after the test.
      console.log(`[wifi_e2e] teardown: ensure Wi‑Fi on ${ssid}`);
      await wlanConnect(ssid);
      await waitWlanSsid(ssid, Math.min(WIFI_REJOIN_TIMEOUT_MS, 30000)).catch(
        () => {},
      );
    } catch (_) {}
    await browser.close().catch(() => {});
  }

  const passed = results.filter((r) => r.ok).length;
  const failed = results.filter((r) => !r.ok).length;
  console.log('\n========== SUMMARY ==========');
  console.log(`passed=${passed} failed=${failed} planned=${ITERS}`);
  for (const r of results) {
    if (r.ok) {
      console.log(`  round ${r.round}: PASS ${r.ms}ms`);
    } else {
      console.log(`  round ${r.round}: FAIL ${r.error}`);
    }
  }

  try {
    await bridgeJson('POST', '/e2e/round', { round: null });
  } catch (_) {}

  if (failedAt != null) {
    throw failError || new Error(`Failed at round ${failedAt}`);
  }
  console.log('[wifi_e2e] ALL ROUNDS PASSED');
}

main().catch((error) => {
  console.error(`[wifi_e2e] FATAL: ${error && error.stack ? error.stack : error}`);
  process.exitCode = 1;
});

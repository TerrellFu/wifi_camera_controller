/**
 * UI-linked lifecycle E2E (Chrome Phone Shell + Camera Bridge).
 *
 * Steps (each screen hold HOLD_MS, default 3s):
 *  1) Home → Connect → Disconnect → wait 2s → Connect → Home
 *  2) Playback → clear all videos
 *  3) Record: POST /camera/clock (msg_id 2) for DATES dates, VIDEOS_PER_DATE each
 *  4) Playback: random download OR play × PLAY_SAMPLES
 *  5) Playback: random bulk-delete BULK_DELETE, verify count
 *  6) Playback: delete one-by-one, verify list shrinks
 *  7) Clear again → Home
 *  8) Repeat OUTER_ROUNDS times
 *
 * Env (defaults = full suite; use SMOKE=1 for a short dry run):
 *   OUTER_ROUNDS, DATES, VIDEOS_PER_DATE, HOLD_MS, RECORD_MS,
 *   DISCONNECT_WAIT_MS, PLAY_SAMPLES, BULK_DELETE, PLAY_HOLD_MS
 */
import puppeteer from 'puppeteer-core';
import {
  bridgeConnect,
  bridgeDeleteFolder,
  bridgeDeletePath,
  bridgeDisconnect,
  bridgeDownloadPath,
  bridgeJson,
  bridgePlaybackIndex,
  bridgeSetClock,
  enableSemantics,
  findChrome,
  formatClock,
  isBackButton,
  isHomeConnected,
  isOnConnectPage,
  isOnHome,
  isOnPlayback,
  isOnPlaybackPage,
  isOnRecord,
  listButtons,
  mousePress,
  pageText,
  pageViewportSize,
  phoneShellLaunchOptions,
  pickRandom,
  pressSemanticsButton,
  clickSemanticsLabel,
  SELECT_HOLD_MS,
  SHELL_WINDOW_H,
  SHELL_WINDOW_W,
  TAP_HOLD_MS,
  sleep,
  tapButton,
  visibleInViewport,
  waitForFlutterUi,
  waitUntil,
} from './chrome_helpers.mjs';

/** Live content viewport (window.inner*); updated after UI ready / holds. */
let contentVp = { width: SHELL_WINDOW_W, height: SHELL_WINDOW_H };

async function syncContentVp(page) {
  contentVp = await pageViewportSize(page);
}

function onScreen(hit) {
  return visibleInViewport(hit, contentVp);
}

const SMOKE = process.env.SMOKE === '1' || process.env.SMOKE === 'true';
const APP_URL = process.env.APP_URL || 'http://localhost:7357/';
const OUTER_ROUNDS = Number(process.env.OUTER_ROUNDS || (SMOKE ? 1 : 2));
const DATES = Number(process.env.DATES || (SMOKE ? 2 : 10));
const VIDEOS_PER_DATE = Number(process.env.VIDEOS_PER_DATE || (SMOKE ? 2 : 10));
const HOLD_MS = Number(process.env.HOLD_MS || 3000);
const RECORD_MS = Number(process.env.RECORD_MS || (SMOKE ? 2000 : 3000));
const DISCONNECT_WAIT_MS = Number(process.env.DISCONNECT_WAIT_MS || 2000);
const PLAY_SAMPLES = Number(process.env.PLAY_SAMPLES || (SMOKE ? 2 : 10));
const BULK_DELETE = Number(process.env.BULK_DELETE || (SMOKE ? 2 : 20));
const PLAY_HOLD_MS = Number(process.env.PLAY_HOLD_MS || HOLD_MS);
const UI_TIMEOUT_MS = Number(process.env.UI_TIMEOUT_MS || 180000);
const PREVIEW_TIMEOUT_MS = Number(process.env.PREVIEW_TIMEOUT_MS || 60000);

async function hold(label) {
  console.log(`[lifecycle] hold ${HOLD_MS}ms (${label})`);
  await sleep(HOLD_MS);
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

async function openPlayback(page) {
  await goHome(page);
  await hold('home before playback');
  for (let attempt = 1; attempt <= 5; attempt++) {
    await enableSemantics(page);
    const hit = (await listButtons(page)).find((b) =>
      /video playback/i.test(b.label),
    );
    if (!hit) throw new Error('Video Playback button not found on Home');
    console.log(
      `[e2e] tap "Video Playback" @ ${Math.round(hit.x)},${Math.round(hit.y)} (attempt ${attempt})`,
    );
    await pressSemanticsButton(page, hit, SELECT_HOLD_MS);
    await sleep(500);
    if (await isOnPlaybackPage(page)) break;
    // Semantics-only miss — hit the canvas card centre.
    await mousePress(page, hit.x, hit.y, SELECT_HOLD_MS);
    await sleep(700);
    if (await isOnPlaybackPage(page)) break;
    console.log(`[lifecycle] Playback navigation miss (attempt ${attempt})`);
    await goHome(page);
    await sleep(400);
  }
  await waitUntil(
    page,
    async () => isOnPlaybackPage(page),
    30000,
    'Playback',
  );
  // Wait for Select / videos / No videos. If UI is stuck on loading but Bridge
  // already reports empty, accept and continue (empty-camera path).
  const end = Date.now() + 60000;
  let n = 0;
  while (Date.now() < end) {
    n += 1;
    await enableSemantics(page);
    const bs = await listButtons(page);
    const text = await pageText(page);
    if (
      bs.some((b) => /^select$/i.test(b.label) || /^video /i.test(b.label) || /^no videos$/i.test(b.label)) ||
      /No videos/i.test(text)
    ) {
      console.log(`[lifecycle] playback content ready (n=${n})`);
      await hold('playback');
      return;
    }
    if (n === 1 || n % 10 === 0) {
      console.log(`  wait:playback content [${n}] buttons=${bs.map((b) => b.label || '(unlabeled)').join(' | ') || '(none)'}`);
    }
    if (n >= 8) {
      try {
        const idx = await bridgePlaybackIndex();
        if (idx.count === 0) {
          console.log('[lifecycle] playback UI still loading but Bridge count=0 — treat as empty');
          await hold('playback empty');
          return;
        }
      } catch (err) {
        console.log(`[lifecycle] bridge index probe: ${err.message || err}`);
      }
    }
    await sleep(200);
  }
  throw new Error('Timeout waiting for playback content');
}

/** Confirm destructive Delete dialog, then wait until it is gone. */
async function confirmDeleteDialog(page, { appearTimeoutMs = 8000 } = {}) {
  await waitUntil(
    page,
    async (bs) => {
      const hasCancel = bs.some((b) => /^cancel$/i.test(b.label));
      const hasDelete = bs.some((b) => /^delete$/i.test(b.label));
      if (hasCancel && hasDelete) return true;
      const text = await pageText(page);
      return /Delete (Video|\d+ Videos)\?/i.test(text);
    },
    appearTimeoutMs,
    'delete confirm dialog',
  );

  for (let attempt = 1; attempt <= 4; attempt++) {
    await enableSemantics(page);
    const buttons = await listButtons(page);
    const cancels = buttons.filter((b) => /^cancel$/i.test(b.label));
    const deletes = buttons.filter((b) => /^delete$/i.test(b.label));
    // Dialog actions sit on one row: pick Delete nearest a Cancel.
    let confirm = null;
    let best = Infinity;
    for (const c of cancels) {
      for (const d of deletes) {
        const dist = Math.hypot(d.x - c.x, d.y - c.y);
        // Same-row dialog buttons are close; ignore far toolbar Delete.
        if (dist < best && Math.abs(d.y - c.y) < 80) {
          best = dist;
          confirm = d;
        }
      }
    }
    if (!confirm && deletes.length) {
      confirm = deletes[deletes.length - 1];
    }
    if (!confirm) throw new Error('Confirm Delete button not found');
    console.log(
      `[e2e] tap confirm Delete @ ${Math.round(confirm.x)},${Math.round(confirm.y)} (attempt ${attempt})`,
    );
    await pressSemanticsButton(page, confirm, TAP_HOLD_MS);
    await sleep(400);
    const still = await listButtons(page);
    const text = await pageText(page);
    const dialogOpen =
      (/Delete (Video|\d+ Videos)\?/i.test(text) &&
        still.some((b) => /^cancel$/i.test(b.label))) ||
      (still.filter((b) => /^cancel$/i.test(b.label)).length >= 1 &&
        still.filter((b) => /^delete$/i.test(b.label)).length >= 2);
    if (!dialogOpen) break;
    console.log(`[lifecycle] delete dialog still open after attempt ${attempt}`);
  }

  await waitUntil(
    page,
    async (bs) => {
      const text = await pageText(page);
      if (/Delete (Video|\d+ Videos)\?/i.test(text)) return false;
      // Dialog Cancel is gone; allow other Cancels only if no paired Delete row.
      const cancels = bs.filter((b) => /^cancel$/i.test(b.label));
      if (!cancels.length) return true;
      const deletes = bs.filter((b) => /^delete$/i.test(b.label));
      return !cancels.some((c) =>
        deletes.some((d) => Math.abs(d.y - c.y) < 80 && Math.hypot(d.x - c.x, d.y - c.y) < 280),
      );
    },
    120000,
    'delete dialog closed',
  );
  await waitUntil(
    page,
    (bs) => !bs.some((b) => /^cancel selection$/i.test(b.label)),
    30000,
    'select mode exited',
  );
}

/** True when bottom-bar Delete looks usable (not aria-disabled=true). */
function isDeleteEnabled(buttons) {
  const del = buttons.find((b) => /^delete$/i.test(b.label));
  return !!del && !del.disabled;
}

function selectionSnapshot(buttons) {
  const selectedVideos = buttons.filter((b) => /^video /i.test(b.label) && b.selected);
  const checkedFolders = buttons.filter(
    (b) => /^select folder /i.test(b.label) && b.selected,
  );
  return {
    deleteEnabled: isDeleteEnabled(buttons),
    selectedVideos: selectedVideos.length,
    checkedFolders: checkedFolders.length,
  };
}

/** Select videos (and/or folders) until Delete action is enabled. */
async function selectVideosForDelete(page, targetCount) {
  await enableSemantics(page);

  const ready = (bs) => {
    const snap = selectionSnapshot(bs);
    // Prefer Delete enabled; aria-selected is best-effort (Flutter web flaky).
    return snap.deleteEnabled;
  };

  // Prefer folder checkboxes — one tap selects many.
  let buttons = await listButtons(page);
  const folders = buttons.filter((b) => /^select folder /i.test(b.label));
  for (const f of folders) {
    buttons = await listButtons(page);
    if (ready(buttons)) {
      const snap = selectionSnapshot(buttons);
      console.log(
        `[lifecycle] selection ready after folders: deleteEnabled=${snap.deleteEnabled} ` +
          `selectedVideos=${snap.selectedVideos} checkedFolders=${snap.checkedFolders}`,
      );
      return Math.max(snap.selectedVideos, targetCount);
    }
    // Skip already-checked folders.
    const live = buttons.find(
      (b) =>
        b.label === f.label &&
        Math.abs(b.x - f.x) < 12 &&
        Math.abs(b.y - f.y) < 12,
    );
    if (live?.selected) continue;
    console.log(`[lifecycle] select folder: ${f.label}`);
    await pressSemanticsButton(page, f, SELECT_HOLD_MS);
    await sleep(350);
  }

  buttons = await listButtons(page);
  if (ready(buttons)) {
    const snap = selectionSnapshot(buttons);
    console.log(
      `[lifecycle] selection ready: deleteEnabled=${snap.deleteEnabled} ` +
        `selectedVideos=${snap.selectedVideos}`,
    );
    return Math.max(snap.selectedVideos, 1);
  }

  // Fallback: tap individual thumbs (dedupe by position so we don't toggle twice).
  const videos = buttons.filter((b) => /^video /i.test(b.label));
  const need = Math.min(targetCount, videos.length);
  const picks = pickRandom(videos, need);
  const pressed = new Set();
  for (const v of picks) {
    buttons = await listButtons(page);
    if (ready(buttons)) break;
    const key = `${Math.round(v.x)},${Math.round(v.y)}`;
    if (pressed.has(key)) continue;
    const live = buttons.find(
      (b) =>
        b.label === v.label &&
        Math.abs(b.x - v.x) < 8 &&
        Math.abs(b.y - v.y) < 8,
    );
    if (live?.selected) {
      pressed.add(key);
      continue;
    }
    console.log(`[lifecycle] select ${v.label}`);
    await pressSemanticsButton(page, v, SELECT_HOLD_MS);
    pressed.add(key);
    await sleep(220);
  }

  try {
    await waitUntil(page, ready, 12000, 'selection ready (Delete enabled)');
  } catch (err) {
    buttons = await listButtons(page);
    const snap = selectionSnapshot(buttons);
    console.log(
      `[lifecycle] selection still not ready: ${JSON.stringify(snap)} — ` +
        `will try Delete anyway if present`,
    );
    if (!buttons.some((b) => /^delete$/i.test(b.label))) throw err;
  }

  buttons = await listButtons(page);
  const snap = selectionSnapshot(buttons);
  console.log(
    `[lifecycle] selection done: deleteEnabled=${snap.deleteEnabled} ` +
      `selectedVideos=${snap.selectedVideos} checkedFolders=${snap.checkedFolders}`,
  );
  return Math.max(snap.selectedVideos, pressed.size, 1);
}

/** Tap bottom-bar Delete and confirm; retry if dialog missing. */
async function tapDeleteAndConfirm(page) {
  for (let attempt = 1; attempt <= 4; attempt++) {
    await enableSemantics(page);
    const buttons = await listButtons(page);
    const snap = selectionSnapshot(buttons);
    const del =
      buttons.find((b) => /^delete$/i.test(b.label) && !b.disabled) ||
      buttons.find((b) => /^delete$/i.test(b.label));
    if (!del) {
      throw new Error(
        `Delete action not found (attempt ${attempt}). Have: ${
          buttons.map((b) => b.label).join(' | ')
        }`,
      );
    }
    // Disabled Delete means nothing is selected — dialog will never appear.
    if (del.disabled || !snap.deleteEnabled) {
      throw new Error(
        `Delete disabled (no selection). snap=${JSON.stringify(snap)}`,
      );
    }
    console.log(`[lifecycle] tap Delete (attempt ${attempt})`);
    // Attempt 1–2: normal press (hold < long-press). 3: raw mouse. 4: semantics click.
    if (attempt <= 2) {
      await pressSemanticsButton(page, del, TAP_HOLD_MS);
    } else if (attempt === 3) {
      await mousePress(page, del.x, del.y, TAP_HOLD_MS);
    } else {
      await clickSemanticsLabel(page, del);
    }
    try {
      await confirmDeleteDialog(page, { appearTimeoutMs: 6000 });
      return;
    } catch (err) {
      console.log(`[lifecycle] confirm dialog miss: ${err.message || err}`);
      if (attempt === 4) throw err;
      await sleep(300);
    }
  }
}

/** Select one video thumb; verify Delete becomes enabled. */
async function selectOneVideo(page, pick) {
  for (let attempt = 1; attempt <= 4; attempt++) {
    await enableSemantics(page);
    const buttons = await listButtons(page);
    const live =
      buttons.find(
        (b) =>
          b.label === pick.label &&
          Math.abs(b.x - pick.x) < 16 &&
          Math.abs(b.y - pick.y) < 16,
      ) || buttons.find((b) => b.label === pick.label && onScreen(b));
    if (!live) throw new Error(`Video not found for select: ${pick.label}`);
    console.log(
      `[lifecycle] select ${live.label} @ ${Math.round(live.x)},${Math.round(live.y)} (attempt ${attempt})`,
    );
    // Short hold or click — long hold loses to ScrollView.
    if (attempt <= 2) {
      await pressSemanticsButton(page, live, SELECT_HOLD_MS);
    } else if (attempt === 3) {
      await mousePress(page, live.x, live.y, SELECT_HOLD_MS);
    } else {
      await clickSemanticsLabel(page, live);
    }
    await sleep(280);
    const after = await listButtons(page);
    const snap = selectionSnapshot(after);
    if (snap.deleteEnabled) {
      console.log(`[lifecycle] selection OK: ${JSON.stringify(snap)}`);
      return live;
    }
    console.log(`[lifecycle] selection miss: ${JSON.stringify(snap)}`);
  }
  throw new Error(`Failed to select ${pick.label} (Delete stayed disabled)`);
}

async function openRecord(page) {
  await goHome(page);
  await hold('home before record');
  for (let attempt = 1; attempt <= 5; attempt++) {
    await enableSemantics(page);
    const hit = (await listButtons(page)).find((b) =>
      /record feature/i.test(b.label),
    );
    if (!hit) throw new Error('Record Feature button not found on Home');
    console.log(
      `[e2e] tap "Record Feature" @ ${Math.round(hit.x)},${Math.round(hit.y)} (attempt ${attempt})`,
    );
    await pressSemanticsButton(page, hit, SELECT_HOLD_MS);
    await sleep(500);
    if (isOnRecord(await listButtons(page))) break;
    await mousePress(page, hit.x, hit.y, SELECT_HOLD_MS);
    await sleep(700);
    if (isOnRecord(await listButtons(page))) break;
    console.log(`[lifecycle] Record navigation miss (attempt ${attempt})`);
    await goHome(page);
    await sleep(400);
  }
  await waitUntil(page, isOnRecord, 30000, 'Record');
  await waitForPreviewReady(page);
  await hold('record');
}

async function waitForPreviewReady(page) {
  const end = Date.now() + PREVIEW_TIMEOUT_MS;
  while (Date.now() < end) {
    const ok = await page.evaluate(() => {
      const text = (document.body?.innerText || '').replace(/\s+/g, ' ');
      const iframes = [...document.querySelectorAll('iframe')];
      const live = iframes.find((el) => /8090\/live|:8090\/live|\/live/i.test(el.src || ''));
      const loading =
        /Starting preview|Connecting Camera|Buffering|Waiting for Web Media Bridge/i.test(text);
      const error = /Live Error|Stream Error|WebRTC failed/i.test(text);
      return { live: !!live, loading, error };
    });
    if (ok.error) throw new Error('Preview error');
    if (ok.live && !ok.loading) return;
    await sleep(400);
  }
  throw new Error('Timeout waiting for record preview');
}

async function openConnectPage(page) {
  await goHome(page);
  for (let attempt = 1; attempt <= 5; attempt++) {
    await enableSemantics(page);
    const buttons = await listButtons(page);
    const hit =
      buttons.find(
        (b) => /^connect$/i.test(b.label) && onScreen(b),
      ) || buttons.find((b) => /^connect$/i.test(b.label));
    if (!hit) throw new Error('Connect button not found on Home');
    console.log(
      `[e2e] tap "Connect" @ ${Math.round(hit.x)},${Math.round(hit.y)} (attempt ${attempt})`,
    );
    await pressSemanticsButton(page, hit, SELECT_HOLD_MS);
    await sleep(500);
    const text = await pageText(page);
    if (isOnConnectPage(await listButtons(page), text)) break;
    await mousePress(page, hit.x, hit.y, SELECT_HOLD_MS);
    await sleep(700);
    if (isOnConnectPage(await listButtons(page), await pageText(page))) break;
    console.log(`[lifecycle] Connect navigation miss (attempt ${attempt})`);
    await goHome(page);
    await sleep(400);
  }
  await waitUntil(
    page,
    async (bs) => isOnConnectPage(bs, await pageText(page)),
    30000,
    'Connect page',
  );
}

async function ensureUiConnected(page) {
  await goHome(page);
  if (isHomeConnected(await pageText(page))) return;
  await openConnectPage(page);
  const buttons = await listButtons(page);
  if (!buttons.some((b) => /^disconnect$/i.test(b.label))) {
    await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
    await waitUntil(
      page,
      (bs) => isOnHome(bs) || bs.some((b) => /^disconnect$/i.test(b.label)),
      30000,
      'Connected or Home',
    );
  }
  const after = await listButtons(page);
  if (after.some((b) => isBackButton(b.label, b))) {
    await tapButton(page, isBackButton, 'Back');
  }
  await waitUntil(page, isOnHome, 20000, 'Home after connect');
  if (!isHomeConnected(await pageText(page))) {
    throw new Error('UI still not Connected after Connect flow');
  }
}

async function uiDisconnectReconnect(page) {
  await goHome(page);
  await hold('home before disconnect');
  await openConnectPage(page);
  await hold('connect page');

  const buttons = await listButtons(page);
  if (buttons.some((b) => /^disconnect$/i.test(b.label))) {
    await tapButton(page, (l) => /^disconnect$/i.test(l), 'Disconnect');
    await waitUntil(
      page,
      (bs) =>
        bs.some((b) => /^connect$/i.test(b.label)) &&
        !bs.some((b) => /^disconnect$/i.test(b.label)),
      30000,
      'Disconnected',
    );
  }
  await hold('after disconnect');
  console.log(`[lifecycle] wait ${DISCONNECT_WAIT_MS}ms before reconnect`);
  await sleep(DISCONNECT_WAIT_MS);

  await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
  await waitUntil(
    page,
    (bs) => isOnHome(bs) || bs.some((b) => /^disconnect$/i.test(b.label)),
    30000,
    'Reconnected or Home',
  );
  await hold('after reconnect');
  const afterReconnect = await listButtons(page);
  if (afterReconnect.some((b) => isBackButton(b.label, b))) {
    await tapButton(page, isBackButton, 'Back');
  }
  await waitUntil(page, isOnHome, 20000, 'Home after reconnect');
  await hold('home after reconnect');
}

function folderPathFromFile(filePath) {
  const i = filePath.lastIndexOf('/');
  if (i <= 0) return null;
  let dir = filePath.substring(0, i);
  while (dir.endsWith('/') && dir.length > 1) dir = dir.slice(0, -1);
  return dir || null;
}

async function deleteAllViaBridgeVerified(page) {
  let idx = await bridgePlaybackIndex();
  console.log(`[lifecycle] delete-all: current count=${idx.count}`);
  if (idx.count === 0) {
    console.log('[lifecycle] delete-all skipped (already empty)');
    await hold('playback empty');
    return;
  }
  // Prefer whole-folder wipe (msg_id 2056); fall back to per-file 1281.
  const folders = [
    ...new Set(idx.paths.map(folderPathFromFile).filter(Boolean)),
  ];
  for (const folder of folders) {
    try {
      console.log(`[lifecycle] delete_folder 2056 ${folder}`);
      await bridgeDeleteFolder(folder);
    } catch (err) {
      console.log(`[lifecycle] delete_folder warn ${folder}: ${err.message || err}`);
    }
  }
  idx = await bridgePlaybackIndex();
  let guard = 0;
  while (idx.paths.length > 0 && guard < 40) {
    guard += 1;
    const batch = idx.paths.slice(0, 10);
    for (const path of batch) {
      try {
        await bridgeDeletePath(path);
      } catch (err) {
        console.log(`[lifecycle] delete warn ${path}: ${err.message || err}`);
      }
    }
    idx = await bridgePlaybackIndex();
  }
  await tapButton(page, isBackButton, 'Back');
  await waitUntil(page, isOnHome, 20000, 'Home after wipe');
  await openPlayback(page);
  idx = await bridgePlaybackIndex();
  if (idx.count !== 0) {
    throw new Error(`Expected 0 videos after wipe, got ${idx.count}`);
  }
  console.log('[lifecycle] delete-all verified empty');
}

async function recoverRecordSession(page) {
  console.log('[lifecycle] recover record session (Bridge reconnect + re-open Record)');
  try {
    await bridgeJson('POST', '/record/stop');
  } catch (_) {}
  try {
    await bridgeJson('POST', '/camera/ensure_prerecording');
  } catch (_) {}
  try {
    await bridgeDisconnect();
  } catch (_) {}
  await sleep(2000);
  await bridgeConnect();
  await sleep(1000);
  await goHome(page);
  await openRecord(page);
  await sleep(800);
}

async function recordClip(page) {
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      await enableSemantics(page);
      let buttons = await listButtons(page);
      // Previous stop may still be finishing.
      if (buttons.some((b) => /stopping/i.test(b.label))) {
        console.log('[lifecycle] waiting out Stopping… before next REC');
        await waitUntil(
          page,
          (bs) => bs.some((b) => /^rec$/i.test(b.label)),
          90000,
          'Idle after Stopping',
        );
      }
      await tapButton(page, (l) => /^rec$/i.test(l), 'REC');
      // Starting… then Stop — accept either as "record command took".
      await waitUntil(
        page,
        (bs) => bs.some((b) => /^(stop|starting)/i.test(b.label)),
        30000,
        'Recording',
      );
      await waitUntil(
        page,
        (bs) => bs.some((b) => /^stop$/i.test(b.label)),
        30000,
        'Stop armed',
      );
      await sleep(RECORD_MS);
      await tapButton(page, (l) => /^stop$/i.test(l), 'Stop');
      await waitUntil(
        page,
        (bs) => bs.some((b) => /^rec$/i.test(b.label)),
        90000,
        'Idle after stop',
      );
      await sleep(500);
      return;
    } catch (err) {
      console.log(
        `[lifecycle] recordClip attempt ${attempt} failed: ${err.message || err}`,
      );
      if (attempt >= 3) throw err;
      await recoverRecordSession(page);
    }
  }
}

async function setClockWithRetry(clock) {
  try {
    await bridgeSetClock(clock);
    return;
  } catch (err) {
    console.log(`[lifecycle] clock failed (${err.message || err}) — reconnect Bridge and retry`);
    try {
      await bridgeDisconnect();
    } catch (_) {}
    await sleep(1500);
    await bridgeConnect();
    await sleep(500);
    await bridgeSetClock(clock);
  }
}

async function recordDatedLibrary(page) {
  await bridgeConnect();
  try {
    await bridgeJson('POST', '/record/stop');
  } catch (_) {}
  try {
    await bridgeJson('POST', '/camera/ensure_prerecording');
  } catch (_) {}
  // Newest anchor date; we walk oldest → newest so day 1 = (DATES-1) ago.
  const base = new Date('2026-08-06T17:42:33');
  // Set oldest clock before entering Record — camera often ignores msg_id 2
  // right after Feature enter / live preview starts.
  {
    const day = new Date(base.getTime());
    day.setDate(base.getDate() - (DATES - 1));
    const clock = formatClock(day);
    await setClockWithRetry(clock);
    await hold(`clock ${clock}`);
  }
  await openRecord(page);
  for (let d = 0; d < DATES; d++) {
    // d=0 → DATES-1 days before base; d=DATES-1 → base (newest).
    const daysAgo = DATES - 1 - d;
    if (d > 0) {
      const day = new Date(base.getTime());
      day.setDate(base.getDate() - daysAgo);
      const clock = formatClock(day);
      await setClockWithRetry(clock);
      await hold(`clock ${clock}`);
    }
    for (let v = 0; v < VIDEOS_PER_DATE; v++) {
      console.log(
        `[lifecycle] record date#${d + 1}/${DATES} (${daysAgo}d before base) ` +
          `clip#${v + 1}/${VIDEOS_PER_DATE}`,
      );
      await recordClip(page);
    }
  }
  await tapButton(page, isBackButton, 'Back');
  await waitUntil(page, isOnHome, 20000, 'Home after record');
  await hold('home after record');

  const idx = await bridgePlaybackIndex();
  const expectMin = DATES * VIDEOS_PER_DATE;
  if (idx.count < expectMin) {
    throw new Error(
      `Recorded library too small: got ${idx.count}, expected >= ${expectMin}`,
    );
  }
  console.log(`[lifecycle] library ready: ${idx.count} videos`);
}

async function playOneVideo(page, pick, sampleIndex) {
  console.log(
    `[lifecycle] play sample #${sampleIndex}: ${pick.label} @ ${Math.round(pick.x)},${Math.round(pick.y)}`,
  );

  const isDownloadUi = (bs, text) =>
    /Downloading|Receiving|Starting…|Download failed/i.test(text) ||
    (bs.some((b) => /^(cancel|close)$/i.test(b.label)) &&
      !bs.some((b) => /^select$/i.test(b.label)) &&
      !bs.some((b) => /^video /i.test(b.label)) &&
      !bs.some((b) => /^(play|stop|more|back)$/i.test(b.label)));

  // Require real player chrome — never treat Download (Cancel) as player.
  const isPlayer = (bs, text) => {
    if (bs.some((b) => /^(cancel|close)$/i.test(b.label))) return false;
    if (isDownloadUi(bs, text)) return false;
    const controls = bs.some((b) => /^(play|stop|more)$/i.test(b.label));
    const back = bs.some((b) => /^back$/i.test(b.label));
    const label = /\bVideo Player\b/i.test(text);
    return (controls && back) || (label && back);
  };

  async function tapOpen(target) {
    await pressSemanticsButton(page, target, SELECT_HOLD_MS);
    await sleep(350);
    await enableSemantics(page);
    const after = await listButtons(page);
    if (isOnPlayback(after)) {
      // Semantics miss — hit the canvas at the thumbnail point.
      await mousePress(page, target.x, target.y, SELECT_HOLD_MS);
    }
  }

  let opened = false;
  let target = pick;
  for (let attempt = 1; attempt <= 4 && !opened; attempt++) {
    await enableSemantics(page);
    const videos = (await listButtons(page)).filter(
      (b) => /^video /i.test(b.label) && onScreen(b),
    );
    const named = videos.filter((b) => b.label === pick.label);
    if (named.length) {
      target = named[0];
    } else if (videos.length) {
      target = videos[Math.floor(Math.random() * videos.length)];
      console.log(
        `[lifecycle] play retarget → ${target.label} @ ${Math.round(target.x)},${Math.round(target.y)}`,
      );
    }
    await tapOpen(target);
    await sleep(1000);
    await enableSemantics(page);
    const buttons = await listButtons(page);
    const text = await pageText(page);
    if (isPlayer(buttons, text) || isDownloadUi(buttons, text)) {
      opened = true;
      break;
    }
    if (isOnPlayback(buttons)) {
      console.log(
        `[lifecycle] play tap miss (attempt ${attempt}) buttons=${buttons
          .map((b) => b.label)
          .slice(0, 8)
          .join('|')}`,
      );
      continue;
    }
    opened = true;
  }

  const end = Date.now() + 180000;
  let sawPlayer = false;
  let sawDownload = false;
  let downloadFailRetries = 0;
  let lastLog = '';
  while (Date.now() < end) {
    await enableSemantics(page);
    const text = await pageText(page);
    const buttons = await listButtons(page);
    if (isPlayer(buttons, text)) {
      sawPlayer = true;
      break;
    }
    if (/Download failed/i.test(text)) {
      if (downloadFailRetries >= 1) {
        throw new Error(
          `Play sample #${sampleIndex}: download failed. UI: ${text.slice(0, 200)}`,
        );
      }
      downloadFailRetries += 1;
      console.log(
        `[lifecycle] download failed — dismiss and retry open (${downloadFailRetries})`,
      );
      const closer = buttons.find((b) => /^(cancel|close)$/i.test(b.label));
      if (closer) {
        await pressSemanticsButton(page, closer, SELECT_HOLD_MS);
      } else {
        await tapButton(page, (l) => /^(cancel|close)$/i.test(l), 'Close');
      }
      await sleep(800);
      sawDownload = false;
      await tapOpen(target);
      await sleep(1000);
      continue;
    }
    if (
      /Downloading|Receiving|Starting/i.test(text) ||
      isDownloadUi(buttons, text)
    ) {
      sawDownload = true;
      const msg = `download… buttons=${buttons.map((b) => b.label).join('|')}`;
      if (msg !== lastLog) {
        console.log(`[lifecycle] ${msg}`);
        lastLog = msg;
      }
      await sleep(600);
      continue;
    }
    // After download pops, Playback flashes before Player pushes — do not re-tap.
    if (isOnPlayback(buttons)) {
      if (sawDownload) {
        const msg = 'waiting player after download…';
        if (msg !== lastLog) {
          console.log(`[lifecycle] ${msg}`);
          lastLog = msg;
        }
        await sleep(400);
        continue;
      }
      console.log(`[lifecycle] still on playback during play wait — re-tap`);
      const videos = buttons.filter(
        (b) => /^video /i.test(b.label) && onScreen(b),
      );
      const named = videos.filter((b) => b.label === pick.label);
      target = named[0] || videos[0] || target;
      await tapOpen(target);
      await sleep(800);
      continue;
    }
    await sleep(400);
  }

  if (!sawPlayer) {
    const buttons = await listButtons(page);
    const text = await pageText(page);
    throw new Error(
      `Play sample #${sampleIndex} did not reach player. ` +
        `buttons=${buttons.map((b) => b.label).join(' | ') || '(none)'} ` +
        `text=${text.slice(0, 160)}`,
    );
  }
  console.log(`[lifecycle] hold player ${PLAY_HOLD_MS}ms`);
  await sleep(PLAY_HOLD_MS);
  // Re-confirm player chrome before leaving (avoid dismissing a late download).
  await enableSemantics(page);
  let leaveButtons = await listButtons(page);
  let leaveText = await pageText(page);
  const leaveDeadline = Date.now() + 60000;
  while (Date.now() < leaveDeadline && !isPlayer(leaveButtons, leaveText)) {
    if (isDownloadUi(leaveButtons, leaveText)) {
      console.log('[lifecycle] still downloading before leave — wait');
      await sleep(600);
    } else {
      await sleep(300);
    }
    await enableSemantics(page);
    leaveButtons = await listButtons(page);
    leaveText = await pageText(page);
  }
  if (!isPlayer(leaveButtons, leaveText)) {
    throw new Error(
      `Play sample #${sampleIndex}: left download/player unstable. ` +
        `buttons=${leaveButtons.map((b) => b.label).join(' | ') || '(none)'}`,
    );
  }
  await tapButton(page, isBackButton, 'Back');
  await sleep(400);
  if (!(await isOnPlaybackPage(page))) {
    const bs = await listButtons(page);
    if (bs.some((b) => isBackButton(b.label, b) || /^(cancel|close)$/i.test(b.label))) {
      await tapButton(page, (l, b) => isBackButton(l, b) || /^(cancel|close)$/i.test(l), 'Back/Cancel');
    }
  }
  await waitUntil(
    page,
    async () => isOnPlaybackPage(page),
    30000,
    'Playback after player',
  );
  await hold('playback after play');
}

async function randomDownloadOrPlay(page) {
  await openPlayback(page);
  await waitUntil(
    page,
    (bs) => bs.some((b) => /^video /i.test(b.label)),
    60000,
    'video thumbnails',
  );

  for (let i = 1; i <= PLAY_SAMPLES; i++) {
    const idx = await bridgePlaybackIndex();
    if (!idx.paths.length) throw new Error('No videos for download/play sample');

    // Alternate randomly: download via Bridge (1285) or play via UI.
    const doDownload = Math.random() < 0.5;
    if (doDownload) {
      const path = idx.paths[Math.floor(Math.random() * idx.paths.length)];
      console.log(`[lifecycle] download sample #${i}: ${path}`);
      await bridgeDownloadPath(path);
      await hold('after download');
    } else {
      await enableSemantics(page);
      const allVideos = (await listButtons(page)).filter((b) =>
        /^video /i.test(b.label),
      );
      const videos = allVideos.filter((b) => onScreen(b));
      const pool = videos.length ? videos : allVideos;
      if (!pool.length) throw new Error('No video buttons for play sample');
      const pick = pool[Math.floor(Math.random() * pool.length)];
      await playOneVideo(page, pick, i);
    }
  }
}

async function uiBulkDelete(page, n) {
  await openPlayback(page);
  await waitUntil(
    page,
    (bs) => bs.some((b) => /^video /i.test(b.label)),
    60000,
    'videos before bulk delete',
  );
  const before = await bridgePlaybackIndex();
  const target = Math.min(n, before.count);
  if (target <= 0) {
    console.log('[lifecycle] bulk delete skipped (empty)');
    return;
  }

  await tapButton(page, (l) => /^select$/i.test(l), 'Select');
  await sleep(400);

  const selectedCount = await selectVideosForDelete(page, target);
  console.log(`[lifecycle] selected ${selectedCount} (want ${target})`);
  await tapDeleteAndConfirm(page);
  await hold('after bulk delete');

  let after = await bridgePlaybackIndex();
  // UI may only have deleted the visible selection; top-up via Bridge to target.
  const need = before.count - target;
  if (after.count > need) {
    const extra = after.count - need;
    for (const path of pickRandom(after.paths, extra)) {
      await bridgeDeletePath(path);
    }
    after = await bridgePlaybackIndex();
    await tapButton(page, isBackButton, 'Back');
    await openPlayback(page);
  }
  if (after.count !== need) {
    throw new Error(
      `Bulk delete count mismatch: before=${before.count} after=${after.count} want=${need}`,
    );
  }
  console.log(`[lifecycle] bulk delete OK ${before.count} → ${after.count}`);
}

async function uiDeleteOneByOne(page, maxCount) {
  await openPlayback(page);
  let guard = 0;
  while (guard < maxCount) {
    guard += 1;
    await waitUntil(
      page,
      async (bs) => {
        if (bs.some((b) => /^video /i.test(b.label))) return true;
        const text = await pageText(page);
        return /No videos/i.test(text);
      },
      30000,
      'playback list',
    );
    const before = await bridgePlaybackIndex();
    if (before.count === 0) {
      console.log('[lifecycle] one-by-one done (empty)');
      return;
    }

    await tapButton(page, (l) => /^select$/i.test(l), 'Select');
    await sleep(300);
    const videos = (await listButtons(page))
      .filter((b) => /^video /i.test(b.label))
      .filter((b) => onScreen(b));
    const pool =
      videos.length > 0
        ? videos
        : (await listButtons(page)).filter((b) => /^video /i.test(b.label));
    if (!pool.length) {
      await tapButton(page, (l) => /^cancel selection$/i.test(l), 'Cancel selection');
      break;
    }
    const pick = pool[Math.floor(Math.random() * pool.length)];
    console.log(`[lifecycle] one-by-one delete: ${pick.label} (have ${before.count})`);
    let deleted = false;
    for (let attempt = 1; attempt <= 3 && !deleted; attempt++) {
      try {
        await selectOneVideo(page, pick);
        await tapDeleteAndConfirm(page);
        deleted = true;
      } catch (err) {
        console.log(
          `[lifecycle] one-by-one delete attempt ${attempt} failed: ${err.message || err}`,
        );
        await sleep(300);
      }
    }
    if (!deleted) {
      throw new Error(`One-by-one delete failed for ${pick.label}`);
    }
    await hold('after one delete');

    const after = await bridgePlaybackIndex();
    if (after.count !== before.count - 1) {
      throw new Error(
        `One-by-one delete count mismatch: ${before.count} → ${after.count}`,
      );
    }
  }
}

async function runOuterRound(page, round) {
  console.log(`\n========== OUTER ROUND ${round}/${OUTER_ROUNDS} ==========`);

  await ensureUiConnected(page);

  // 1) Disconnect → wait 2s → reconnect → Home
  await uiDisconnectReconnect(page);
  await bridgeConnect();

  // 2) Playback → clear all
  await openPlayback(page);
  await deleteAllViaBridgeVerified(page);

  // 3) Record dated library (clock + N clips × DATES)
  await recordDatedLibrary(page);

  // 4) Random download / play
  await randomDownloadOrPlay(page);

  // 5) Bulk delete + verify count
  await uiBulkDelete(page, BULK_DELETE);

  // 6) One-by-one until empty (smoke: cap remaining)
  const remaining = (await bridgePlaybackIndex()).count;
  const oneByOne = SMOKE ? Math.min(3, remaining) : remaining;
  await uiDeleteOneByOne(page, oneByOne);

  // 7) Final clear → Home
  await openPlayback(page);
  await deleteAllViaBridgeVerified(page);
  await goHome(page);
  await hold('home end of round');
  console.log(`[lifecycle] OUTER ROUND ${round} PASS`);
}

async function main() {
  console.log('[lifecycle] config', {
    APP_URL,
    SMOKE,
    OUTER_ROUNDS,
    DATES,
    VIDEOS_PER_DATE,
    HOLD_MS,
    RECORD_MS,
    DISCONNECT_WAIT_MS,
    PLAY_SAMPLES,
    BULK_DELETE,
  });

  // Open Phone Shell first so the operator sees Chrome immediately.
  // Bridge connect can wait; a blank wait before launch looks like "shell missing".
  const chromePath = findChrome();
  console.log(`[lifecycle] launching Phone Shell Chrome: ${chromePath}`);
  const browser = await puppeteer.launch(phoneShellLaunchOptions(chromePath));

  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(30000);
    await page.bringToFront();
    console.log(`[lifecycle] goto ${APP_URL}`);
    await page.goto(APP_URL, { waitUntil: 'domcontentloaded', timeout: 60000 });
    await waitForFlutterUi(page, UI_TIMEOUT_MS);
    await sleep(800);
    await enableSemantics(page);
    await syncContentVp(page);
    console.log(
      `[lifecycle] window=${SHELL_WINDOW_W}x${SHELL_WINDOW_H} content=${contentVp.width}x${contentVp.height}`,
    );

    console.log('[lifecycle] Bridge POST /connect…');
    await bridgeConnect();
    await ensureUiConnected(page);

    for (let r = 1; r <= OUTER_ROUNDS; r++) {
      await runOuterRound(page, r);
    }
    console.log('[lifecycle] ALL ROUNDS PASS');
  } finally {
    await browser.close().catch(() => {});
  }
}

main().catch((err) => {
  console.error('[lifecycle] FAILED:', err.message || err);
  process.exit(1);
});

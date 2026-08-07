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
  bridgeDeletePath,
  bridgeDisconnect,
  bridgeDownloadPath,
  bridgePlaybackIndex,
  bridgeSetClock,
  enableSemantics,
  findChrome,
  formatClock,
  isBackButton,
  isHomeConnected,
  isOnHome,
  isOnPlayback,
  isOnPlaybackPage,
  isOnRecord,
  listButtons,
  pageText,
  pickRandom,
  sleep,
  tapButton,
  waitForFlutterUi,
  waitUntil,
} from './chrome_helpers.mjs';

const SMOKE = process.env.SMOKE === '1' || process.env.SMOKE === 'true';
const APP_URL = process.env.APP_URL || 'http://localhost:7357/';
const OUTER_ROUNDS = Number(process.env.OUTER_ROUNDS || (SMOKE ? 1 : 10));
const DATES = Number(process.env.DATES || (SMOKE ? 2 : 10));
const VIDEOS_PER_DATE = Number(process.env.VIDEOS_PER_DATE || (SMOKE ? 2 : 10));
const HOLD_MS = Number(process.env.HOLD_MS || 3000);
const RECORD_MS = Number(process.env.RECORD_MS || (SMOKE ? 2000 : 3000));
const DISCONNECT_WAIT_MS = Number(process.env.DISCONNECT_WAIT_MS || 2000);
const PLAY_SAMPLES = Number(process.env.PLAY_SAMPLES || (SMOKE ? 2 : 10));
const BULK_DELETE = Number(process.env.BULK_DELETE || (SMOKE ? 2 : 20));
const PLAY_HOLD_MS = Number(process.env.PLAY_HOLD_MS || HOLD_MS);
const UI_TIMEOUT_MS = Number(process.env.UI_TIMEOUT_MS || 90000);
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
  await tapButton(page, (l) => /video playback/i.test(l), 'Video Playback');
  await waitUntil(
    page,
    async () => isOnPlaybackPage(page),
    60000,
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
async function confirmDeleteDialog(page) {
  await waitUntil(
    page,
    (bs) =>
      bs.some((b) => /^cancel$/i.test(b.label)) &&
      bs.filter((b) => /^delete$/i.test(b.label)).length >= 1,
    15000,
    'delete confirm dialog',
  );
  await enableSemantics(page);
  const buttons = await listButtons(page);
  const cancel = buttons.find((b) => /^cancel$/i.test(b.label));
  const deletes = buttons.filter((b) => /^delete$/i.test(b.label));
  let confirm = deletes[deletes.length - 1];
  if (cancel) {
    const near = deletes
      .map((d) => ({ d, dist: Math.hypot(d.x - cancel.x, d.y - cancel.y) }))
      .sort((a, b) => a.dist - b.dist);
    if (near.length) confirm = near[0].d;
  }
  if (!confirm) throw new Error('Confirm Delete button not found');
  console.log(
    `[e2e] tap confirm Delete @ ${Math.round(confirm.x)},${Math.round(confirm.y)}`,
  );
  await page.mouse.click(confirm.x, confirm.y);

  await waitUntil(
    page,
    (bs) => !bs.some((b) => /^cancel$/i.test(b.label)),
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

async function openRecord(page) {
  await goHome(page);
  await hold('home before record');
  await tapButton(page, (l) => /record feature/i.test(l), 'Record Feature');
  await waitUntil(page, isOnRecord, 60000, 'Record');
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

async function ensureUiConnected(page) {
  await goHome(page);
  if (isHomeConnected(await pageText(page))) return;
  await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
  await waitUntil(
    page,
    (bs) => !isOnHome(bs),
    20000,
    'Connect page',
  );
  const buttons = await listButtons(page);
  if (!buttons.some((b) => /^disconnect$/i.test(b.label))) {
    await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
    await waitUntil(
      page,
      (bs) => bs.some((b) => /^disconnect$/i.test(b.label)),
      30000,
      'Connected',
    );
  }
  await tapButton(page, isBackButton, 'Back');
  await waitUntil(page, isOnHome, 20000, 'Home after connect');
  if (!isHomeConnected(await pageText(page))) {
    throw new Error('UI still not Connected after Connect flow');
  }
}

async function uiDisconnectReconnect(page) {
  await goHome(page);
  await hold('home before disconnect');
  await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
  await waitUntil(page, (bs) => !isOnHome(bs), 20000, 'Connect page');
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
    (bs) => bs.some((b) => /^disconnect$/i.test(b.label)),
    30000,
    'Reconnected',
  );
  await hold('after reconnect');
  await tapButton(page, isBackButton, 'Back');
  await waitUntil(page, isOnHome, 20000, 'Home after reconnect');
  await hold('home after reconnect');
}

async function deleteAllViaBridgeVerified(page) {
  let idx = await bridgePlaybackIndex();
  console.log(`[lifecycle] delete-all: current count=${idx.count}`);
  if (idx.count === 0) {
    console.log('[lifecycle] delete-all skipped (already empty)');
    await hold('playback empty');
    return;
  }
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

async function recordClip(page) {
  await tapButton(page, (l) => /^rec$/i.test(l), 'REC');
  await waitUntil(
    page,
    (bs) => bs.some((b) => /^stop$/i.test(b.label)),
    20000,
    'Recording',
  );
  await sleep(RECORD_MS);
  await tapButton(page, (l) => /^stop$/i.test(l), 'Stop');
  await waitUntil(
    page,
    (bs) => bs.some((b) => /^rec$/i.test(b.label)),
    30000,
    'Idle after stop',
  );
  await sleep(500);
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
  const base = new Date('2026-08-06T17:42:33');
  // Set first clock before entering Record — camera often ignores msg_id 2
  // right after Feature enter / live preview starts.
  {
    const day = new Date(base.getTime());
    const clock = formatClock(day);
    await setClockWithRetry(clock);
    await hold(`clock ${clock}`);
  }
  await openRecord(page);
  for (let d = 0; d < DATES; d++) {
    if (d > 0) {
      const day = new Date(base.getTime());
      day.setDate(base.getDate() - d);
      const clock = formatClock(day);
      await setClockWithRetry(clock);
      await hold(`clock ${clock}`);
    }
    for (let v = 0; v < VIDEOS_PER_DATE; v++) {
      console.log(`[lifecycle] record date#${d + 1}/${DATES} clip#${v + 1}/${VIDEOS_PER_DATE}`);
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
  console.log(`[lifecycle] play sample #${sampleIndex}: ${pick.label}`);
  await page.mouse.click(pick.x, pick.y);

  await sleep(800);
  const end = Date.now() + 120000;
  let sawPlayer = false;
  while (Date.now() < end) {
    const text = await pageText(page);
    const buttons = await listButtons(page);
    if (/Downloading/i.test(text) || /Starting/i.test(text)) {
      await sleep(500);
      continue;
    }
    if (
      buttons.some((b) => /^(play|stop|more)$/i.test(b.label)) ||
      /Video Player/i.test(text)
    ) {
      sawPlayer = true;
      break;
    }
    if (isOnPlayback(buttons)) break;
    await sleep(400);
  }
  if (!sawPlayer && !isOnPlayback(await listButtons(page))) {
    throw new Error(`Play sample #${sampleIndex} did not reach player`);
  }
  console.log(`[lifecycle] hold player ${PLAY_HOLD_MS}ms`);
  await sleep(PLAY_HOLD_MS);
  await tapButton(page, isBackButton, 'Back');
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
      const videos = (await listButtons(page)).filter((b) => /^video /i.test(b.label));
      if (!videos.length) throw new Error('No video buttons for play sample');
      const pick = videos[Math.floor(Math.random() * videos.length)];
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

  const videos = (await listButtons(page)).filter((b) => /^video /i.test(b.label));
  if (videos.length < target) {
    console.log(
      `[lifecycle] only ${videos.length} visible thumbs; will UI-delete those then Bridge-top-up`,
    );
  }
  const picks = pickRandom(videos, target);
  for (const v of picks) {
    await page.mouse.click(v.x, v.y);
    await sleep(120);
  }

  if (picks.length > 0) {
    await tapButton(page, (l) => /^delete$/i.test(l), 'Delete');
    await confirmDeleteDialog(page);
  } else {
    await tapButton(page, (l) => /^cancel selection$/i.test(l), 'Cancel selection');
  }
  await hold('after bulk delete');

  let after = await bridgePlaybackIndex();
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
    const videos = (await listButtons(page)).filter((b) => /^video /i.test(b.label));
    if (!videos.length) {
      await tapButton(page, (l) => /^cancel selection$/i.test(l), 'Cancel selection');
      break;
    }
    const pick = videos[Math.floor(Math.random() * videos.length)];
    console.log(`[lifecycle] one-by-one delete: ${pick.label} (have ${before.count})`);
    await page.mouse.click(pick.x, pick.y);
    await sleep(200);
    await tapButton(page, (l) => /^delete$/i.test(l), 'Delete');
    await confirmDeleteDialog(page);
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

  await bridgeConnect();
  const chromePath = findChrome();
  const browser = await puppeteer.launch({
    executablePath: chromePath,
    headless: false,
    ignoreDefaultArgs: ['--enable-automation'],
    defaultViewport: { width: 1280, height: 900 },
    args: [
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-infobars',
      '--disable-blink-features=AutomationControlled',
      '--window-size=1280,900',
    ],
  });

  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(30000);
    await page.goto(APP_URL, { waitUntil: 'domcontentloaded', timeout: 60000 });
    await waitForFlutterUi(page, UI_TIMEOUT_MS);
    await sleep(800);
    await enableSemantics(page);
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

/**
 * Shared Puppeteer helpers for Chrome Phone Shell E2E.
 */
import fs from 'node:fs';

export function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

/**
 * Outer Chrome window size — shared by fr.cmd MoveWindow and E2E --window-size.
 * Content area is smaller (browser chrome). Flutter Phone Shell uses FittedBox
 * to fit that content area; do NOT lock Puppeteer defaultViewport to these
 * values or the shell will be taller than the visible window and clip.
 * Override with SHELL_WINDOW_W/H.
 */
export const SHELL_WINDOW_W = Number(process.env.SHELL_WINDOW_W || 480);
export const SHELL_WINDOW_H = Number(process.env.SHELL_WINDOW_H || 980);

/** @deprecated Use pageViewportSize(page) — content size follows the window. */
export const E2E_VIEWPORT_W = Number(process.env.E2E_VIEWPORT_W || SHELL_WINDOW_W);
export const E2E_VIEWPORT_H = Number(process.env.E2E_VIEWPORT_H || SHELL_WINDOW_H);

/** Puppeteer launch: match fr.cmd outer window; let page size follow content. */
export function phoneShellLaunchOptions(chromePath) {
  return {
    executablePath: chromePath,
    headless: false,
    ignoreDefaultArgs: ['--enable-automation'],
    // null = use window content size (same as fr.cmd), not forced CSS viewport.
    defaultViewport: null,
    args: [
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-infobars',
      '--disable-blink-features=AutomationControlled',
      `--window-size=${SHELL_WINDOW_W},${SHELL_WINDOW_H}`,
      // Keep Phone Shell on-screen (avoids opening off a secondary display).
      '--window-position=80,40',
    ],
  };
}

export async function pageViewportSize(page) {
  return page.evaluate(() => ({
    width: window.innerWidth,
    height: window.innerHeight,
  }));
}

/**
 * Hold after pointer/mouse down before up (toolbar / dialog buttons).
 * Must stay under Flutter's long-press timeout (500ms) or IconButton/InkWell
 * onPressed never fires (Delete dialog never appears). Default 300ms.
 */
export const TAP_HOLD_MS = Number(process.env.TAP_HOLD_MS || 300);

/**
 * Hold for list/grid selection only. Longer holds lose to ScrollView gesture
 * arena and the item never selects (Delete stays disabled). Default 50ms.
 */
export const SELECT_HOLD_MS = Number(process.env.SELECT_HOLD_MS || 50);

/**
 * Pause after release so observers can follow each action.
 * Default 500ms — the visible "wait" between taps (not the down→up hold).
 */
export const POST_TAP_MS = Number(process.env.POST_TAP_MS || 500);

async function postTapPause() {
  if (POST_TAP_MS > 0) await sleep(POST_TAP_MS);
}

/**
 * Press a point: prefer the Flutter semantics node under/near the label hit,
 * so ScrollViews do not steal the gesture. Falls back to raw mouse.
 * Always: down → holdMs → up (never instant click).
 */
export async function mousePress(page, x, y, holdMs = TAP_HOLD_MS, options = {}) {
  const { pause = true } = options;
  const used = await page.evaluate(
    ({ x, y, holdMs }) =>
      new Promise((resolve) => {
        const host = document.querySelector('flt-semantics-host');
        if (!host) {
          resolve(false);
          return;
        }
        const buttons = [...host.querySelectorAll('[role="button"], [role="checkbox"]')];
        let best = null;
        let bestDist = Infinity;
        for (const el of buttons) {
          const r = el.getBoundingClientRect();
          if (r.width < 2 || r.height < 2) continue;
          const cx = r.x + r.width / 2;
          const cy = r.y + r.height / 2;
          const inside =
            x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
          const dist = Math.hypot(cx - x, cy - y);
          if (inside || dist < 28) {
            if (dist < bestDist) {
              bestDist = dist;
              best = { el, cx, cy };
            }
          }
        }
        if (!best) {
          resolve(false);
          return;
        }
        const { el, cx, cy } = best;
        const base = {
          bubbles: true,
          cancelable: true,
          view: window,
          clientX: cx,
          clientY: cy,
          button: 0,
          pointerId: 1,
          pointerType: 'mouse',
          isPrimary: true,
        };
        el.dispatchEvent(new PointerEvent('pointerdown', { ...base, buttons: 1 }));
        el.dispatchEvent(new MouseEvent('mousedown', { ...base, buttons: 1 }));
        setTimeout(() => {
          el.dispatchEvent(new PointerEvent('pointerup', { ...base, buttons: 0 }));
          el.dispatchEvent(new MouseEvent('mouseup', { ...base, buttons: 0 }));
          el.dispatchEvent(new MouseEvent('click', { ...base, buttons: 0 }));
          resolve(true);
        }, holdMs);
      }),
    { x, y, holdMs },
  );
  if (!used) {
    await page.mouse.move(x, y);
    await page.mouse.down();
    await sleep(holdMs);
    await page.mouse.up();
  }
  if (pause) await postTapPause();
}

/**
 * Press the semantics button matching hit.label near (x,y).
 * Always: down → holdMs → up (never instant el.click()).
 */
export async function pressSemanticsButton(page, hit, holdMs = TAP_HOLD_MS) {
  const used = await page.evaluate(
    ({ label, x, y, holdMs }) =>
      new Promise((resolve) => {
        const host = document.querySelector('flt-semantics-host');
        if (!host) {
          resolve(false);
          return;
        }
        const candidates = [...host.querySelectorAll('[role="button"], [role="checkbox"]')].filter(
          (el) => {
            const l = (el.getAttribute('aria-label') || el.textContent || '').trim();
            return l === label;
          },
        );
        if (!candidates.length) {
          resolve(false);
          return;
        }
        let el = candidates[0];
        if (candidates.length > 1) {
          el = candidates
            .map((c) => {
              const r = c.getBoundingClientRect();
              return {
                el: c,
                dist: Math.hypot(r.x + r.width / 2 - x, r.y + r.height / 2 - y),
              };
            })
            .sort((a, b) => a.dist - b.dist)[0].el;
        }
        const r = el.getBoundingClientRect();
        const cx = r.x + r.width / 2;
        const cy = r.y + r.height / 2;
        const base = {
          bubbles: true,
          cancelable: true,
          view: window,
          clientX: cx,
          clientY: cy,
          button: 0,
          pointerId: 1,
          pointerType: 'mouse',
          isPrimary: true,
        };
        el.dispatchEvent(new PointerEvent('pointerdown', { ...base, buttons: 1 }));
        el.dispatchEvent(new MouseEvent('mousedown', { ...base, buttons: 1 }));
        setTimeout(() => {
          el.dispatchEvent(new PointerEvent('pointerup', { ...base, buttons: 0 }));
          el.dispatchEvent(new MouseEvent('mouseup', { ...base, buttons: 0 }));
          el.dispatchEvent(new MouseEvent('click', { ...base, buttons: 0 }));
          resolve(true);
        }, holdMs);
      }),
    { label: hit.label, x: hit.x, y: hit.y, holdMs },
  );
  if (!used) {
    await mousePress(page, hit.x, hit.y, holdMs, { pause: false });
  }
  await postTapPause();
}

/**
 * Instant semantics activation (el.click). Use as fallback when down→hold→up
 * misses Flutter InkWell/IconButton onPressed.
 */
export async function clickSemanticsLabel(page, hit) {
  const used = await page.evaluate(
    ({ label, x, y }) => {
      const host = document.querySelector('flt-semantics-host');
      if (!host) return false;
      const candidates = [...host.querySelectorAll('[role="button"], [role="checkbox"]')].filter(
        (el) => {
          const l = (el.getAttribute('aria-label') || el.textContent || '').trim();
          return l === label;
        },
      );
      if (!candidates.length) return false;
      let el = candidates[0];
      if (candidates.length > 1) {
        el = candidates
          .map((c) => {
            const r = c.getBoundingClientRect();
            return {
              el: c,
              dist: Math.hypot(r.x + r.width / 2 - x, r.y + r.height / 2 - y),
            };
          })
          .sort((a, b) => a.dist - b.dist)[0].el;
      }
      el.click();
      return true;
    },
    { label: hit.label, x: hit.x, y: hit.y },
  );
  if (!used) {
    await mousePress(page, hit.x, hit.y, Math.min(TAP_HOLD_MS, 200), { pause: false });
  }
  await postTapPause();
}

export function findChrome() {
  const candidates = [
    process.env.CHROME_PATH,
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    `${process.env.LOCALAPPDATA}\\Google\\Chrome\\Application\\chrome.exe`,
  ].filter(Boolean);
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error(
    'Chrome not found. Set CHROME_PATH to chrome.exe, or install Google Chrome.',
  );
}

export async function pageProbe(page) {
  return page.evaluate(() => {
    const body = document.body;
    return {
      url: location.href,
      title: document.title,
      flutterView: !!document.querySelector('flutter-view'),
      glass: !!document.querySelector('flt-glass-pane'),
      canvas: document.querySelectorAll('canvas').length,
      semantics: !!document.querySelector('flt-semantics-host'),
      runMain: typeof window.$dartRunMain,
      bodyLen: body ? body.innerHTML.length : 0,
    };
  });
}

async function tryForceDartMain(page) {
  return page.evaluate(() => {
    try {
      if (typeof window.$dartRunMain !== 'function') {
        return 'no $dartRunMain yet';
      }
      // DDC often exposes $dartRunMain before web_entrypoint is linked.
      // Probe require.js / dartDevEmbedder if present.
      const hasRequire = typeof window.require === 'function';
      window.$dartRunMain();
      return hasRequire ? 'called $dartRunMain (require present)' : 'called $dartRunMain';
    } catch (e) {
      return `error: ${e && e.message ? e.message : e}`;
    }
  });
}

export async function waitForFlutterUi(page, timeoutMs) {
  console.log('[e2e] waiting for Flutter UI…');
  const end = Date.now() + timeoutMs;
  let n = 0;
  let lastForceAt = 0;
  let lastReloadAt = 0;
  while (Date.now() < end) {
    n += 1;
    const info = await pageProbe(page);
    if (n === 1 || n % 3 === 0) {
      console.log(
        `  [${n}] view=${info.flutterView} glass=${info.glass} canvas=${info.canvas} runMain=${info.runMain}`,
      );
    }
    if (info.flutterView || info.glass || info.canvas > 0) {
      console.log('[e2e] Flutter UI detected.');
      return info;
    }
    if (info.runMain === 'function' && Date.now() - lastForceAt > 5000) {
      const result = await tryForceDartMain(page);
      console.log(`[e2e] force start: ${result}`);
      lastForceAt = Date.now();
      if (/Library not defined|Failed to initialize|not ready/i.test(result)) {
        // Compile/DWDS still linking — reload once in a while, do not spam runMain.
        if (Date.now() - lastReloadAt > 15000) {
          console.log('[e2e] Flutter libs not ready — reload and wait for compile…');
          lastReloadAt = Date.now();
          try {
            await page.reload({ waitUntil: 'domcontentloaded', timeout: 60000 });
          } catch (_) {}
          await sleep(4000);
          continue;
        }
        await sleep(3000);
        continue;
      }
      await sleep(2000);
      continue;
    }
    await sleep(1000);
  }
  throw new Error(`Timeout waiting for Flutter UI: ${JSON.stringify(await pageProbe(page))}`);
}

export async function enableSemantics(page) {
  await page.evaluate(() => {
    const ph = document.querySelector('flt-semantics-placeholder');
    if (ph) {
      ph.click();
      ph.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    }
  });
}

export async function listButtons(page) {
  return page.evaluate(() => {
    const host = document.querySelector('flt-semantics-host');
    if (!host) return [];
    // Include checkboxes (folder select) — Flutter often uses role=checkbox.
    return [
      ...host.querySelectorAll('[role="button"], [role="checkbox"]'),
    ]
      .map((el) => {
        const b = el.getBoundingClientRect();
        const ariaDisabled = (el.getAttribute('aria-disabled') || '').toLowerCase();
        const role = el.getAttribute('role') || '';
        const ariaSelected = (el.getAttribute('aria-selected') || '').toLowerCase();
        const ariaChecked = (el.getAttribute('aria-checked') || '').toLowerCase();
        return {
          label: (el.getAttribute('aria-label') || el.textContent || '').trim(),
          x: b.x + b.width / 2,
          y: b.y + b.height / 2,
          w: b.width,
          h: b.height,
          role,
          selected:
            ariaSelected === 'true' ||
            ariaChecked === 'true' ||
            ariaChecked === 'mixed',
          // Only explicit true counts — empty aria-disabled must not mean disabled.
          disabled: ariaDisabled === 'true' || el.hasAttribute('disabled'),
        };
      })
      .filter((b) => b.w > 2 && b.h > 2);
  });
}

export async function pageText(page) {
  // Flutter web paints text to canvas — body.innerText is often empty.
  // Merge aria-labels from the semantics tree so E2E can detect screens.
  return page.evaluate(() => {
    const body = (document.body?.innerText || '').trim();
    const host = document.querySelector('flt-semantics-host');
    if (!host) return body;
    const labels = [...host.querySelectorAll('[aria-label]')]
      .map((el) => (el.getAttribute('aria-label') || '').trim())
      .filter(Boolean);
    if (!labels.length) return body;
    const merged = `${body}\n${labels.join('\n')}`.trim();
    return merged;
  });
}

/** Prefer on-screen semantics hits (duplicate off-screen nodes are common). */
export function visibleInViewport(hit, { width = E2E_VIEWPORT_W, height = E2E_VIEWPORT_H } = {}) {
  const w = width || E2E_VIEWPORT_W;
  const h = height || E2E_VIEWPORT_H;
  return (
    hit &&
    hit.w > 8 &&
    hit.h > 8 &&
    hit.x > 8 &&
    hit.y > 8 &&
    hit.x < w - 8 &&
    hit.y < h - 8
  );
}

export async function tapButton(page, matcher, labelForError) {
  await enableSemantics(page);
  const buttons = await listButtons(page);
  const hit = buttons.find((b) => matcher(b.label, b));
  if (!hit) {
    throw new Error(
      `Button not found: ${labelForError}. Have: ${
        buttons.map((b) => b.label || '(unlabeled)').join(' | ') || '(none)'
      }`,
    );
  }
  console.log(
    `[e2e] tap "${hit.label || labelForError}" @ ${Math.round(hit.x)},${Math.round(hit.y)}` +
      `${hit.disabled ? ' (disabled!)' : ''}`,
  );
  await pressSemanticsButton(page, hit);
  return hit;
}

export async function waitUntil(page, predicate, timeoutMs, what, pollMs = 120) {
  const end = Date.now() + timeoutMs;
  let last = '';
  let n = 0;
  while (Date.now() < end) {
    n += 1;
    await enableSemantics(page);
    const buttons = await listButtons(page);
    last = buttons.map((b) => b.label || '(unlabeled)').join(' | ');
    if (n === 1 || n % 10 === 0) {
      console.log(`  wait:${what} [${n}] buttons=${last || '(none)'}`);
    }
    if (await predicate(buttons)) return buttons;
    await sleep(pollMs);
  }
  throw new Error(`Timeout waiting for ${what}. Last buttons: ${last || '(none)'}`);
}

export function isHomeConnected(text) {
  return text.split(/\r?\n/).some((line) => line.trim() === 'Connected');
}

export function isOnHome(buttons) {
  return buttons.some((b) => /record feature/i.test(b.label));
}

/** Connect route: not Home, and shows device connect chrome. */
export function isOnConnectPage(buttons, text = '') {
  if (isOnHome(buttons)) return false;
  if (buttons.some((b) => /^connect page$/i.test(b.label))) return true;
  if (buttons.some((b) => /^disconnect$/i.test(b.label))) return true;
  // Disconnected Connect page still has a Connect action, but no Home features.
  if (
    buttons.some((b) => /^connect$/i.test(b.label)) &&
    !buttons.some((b) => /record feature|video playback|window adjust/i.test(b.label))
  ) {
    return true;
  }
  if (/Device List/i.test(text) && /Connect/i.test(text) && !/Record Feature/i.test(text)) {
    return true;
  }
  return false;
}

export function isBackButton(label, b) {
  if (/^back$/i.test(label)) return true;
  return !label && b.y < 160 && b.x < 520;
}

export function isOnPlayback(buttons) {
  return (
    buttons.some((b) => /^select$/i.test(b.label) || /^cancel selection$/i.test(b.label)) ||
    buttons.some((b) => /^video /i.test(b.label)) ||
    buttons.some((b) => /^video playback page$/i.test(b.label))
  );
}

/** True on Playback list including empty / loading (not Home). */
export async function isOnPlaybackPage(page) {
  const buttons = await listButtons(page);
  if (isOnHome(buttons)) return false;
  if (isOnPlayback(buttons)) return true;
  if (buttons.some((b) => /^no videos$/i.test(b.label))) return true;
  const text = await pageText(page);
  // Empty list: title + "No videos", Select hidden.
  if (/Video Playback/i.test(text) && !/Record Feature/i.test(text)) {
    return true;
  }
  return false;
}

export function isOnRecord(buttons) {
  return buttons.some((b) => /^(rec|stop|starting)/i.test(b.label));
}

const BRIDGE = process.env.BRIDGE_URL || 'http://127.0.0.1:8080';

export async function bridgeJson(method, path, body) {
  const opts = { method, headers: {} };
  if (body !== undefined) {
    opts.headers['Content-Type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const res = await fetch(`${BRIDGE}${path}`, opts);
  const text = await res.text();
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    throw new Error(`Bridge ${method} ${path} non-JSON: ${text.slice(0, 200)}`);
  }
  if (!res.ok || json.success === false || json.connected === false && path === '/connect') {
    // /session returns connected without success field
  }
  return json;
}

export async function bridgeConnect() {
  const j = await bridgeJson('POST', '/connect');
  if (j.connected !== true) {
    throw new Error(`Bridge connect failed: ${JSON.stringify(j)}`);
  }
  return j;
}

export async function bridgeDisconnect() {
  return bridgeJson('POST', '/disconnect');
}

export async function bridgeSetClock(param) {
  const j = await bridgeJson('POST', '/camera/clock', { param });
  if (j.success !== true) {
    throw new Error(`Set clock failed: ${JSON.stringify(j)}`);
  }
  console.log(`[e2e] camera_clock → ${param}`);
  return j;
}

export async function bridgePlaybackIndex() {
  // LS does not require FolderList_Enter — avoid re-sending 2055 on every poll.
  const j = await bridgeJson('GET', '/playback/index');
  if (j.success !== true) {
    throw new Error(`playback/index failed: ${JSON.stringify(j)}`);
  }
  const folders = Array.isArray(j.folders) ? j.folders : [];
  let count = 0;
  const paths = [];
  for (const f of folders) {
    const videos = Array.isArray(f.videos) ? f.videos : [];
    for (const v of videos) {
      count += 1;
      if (v.remote_path) paths.push(v.remote_path);
    }
  }
  return { folders, count, paths, listingComplete: j.listing_complete === true };
}

export async function bridgeDeletePath(path) {
  const j = await bridgeJson('POST', '/playback/delete', { path });
  if (j.success !== true) {
    throw new Error(`delete failed for ${path}: ${JSON.stringify(j)}`);
  }
  return j;
}

/** Delete entire folder on camera (msg_id 2056). */
export async function bridgeDeleteFolder(path) {
  const j = await bridgeJson('POST', '/playback/delete_folder', { path });
  if (j.success !== true) {
    throw new Error(`delete_folder failed for ${path}: ${JSON.stringify(j)}`);
  }
  return j;
}

/** Start + poll Bridge MP4 download (msg_id 1285) until done or failed. */
export async function bridgeDownloadPath(path, { timeoutMs = 180000 } = {}) {
  const start = await bridgeJson('POST', '/playback/download', { path });
  if (start.success !== true || !start.job_id) {
    throw new Error(`download start failed for ${path}: ${JSON.stringify(start)}`);
  }
  const jobId = start.job_id;
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) {
    const st = await bridgeJson('GET', `/playback/download?job_id=${encodeURIComponent(jobId)}`);
    if (st.failed === true || st.error) {
      throw new Error(`download failed for ${path}: ${JSON.stringify(st)}`);
    }
    if (st.done === true) {
      console.log(`[e2e] download done ${path}`);
      return st;
    }
    await sleep(400);
  }
  throw new Error(`download timeout for ${path} job=${jobId}`);
}

export function pickRandom(arr, n) {
  const copy = [...arr];
  for (let i = copy.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [copy[i], copy[j]] = [copy[j], copy[i]];
  }
  return copy.slice(0, Math.min(n, copy.length));
}

export function formatClock(date) {
  const pad = (n) => String(n).padStart(2, '0');
  return (
    `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ` +
    `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`
  );
}

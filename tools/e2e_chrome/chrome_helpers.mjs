/**
 * Shared Puppeteer helpers for Chrome Phone Shell E2E.
 */
import fs from 'node:fs';

export function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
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
      if (typeof window.$dartRunMain === 'function') {
        window.$dartRunMain();
        return 'called $dartRunMain';
      }
      return 'no $dartRunMain yet';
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
  while (Date.now() < end) {
    n += 1;
    const info = await pageProbe(page);
    if (n === 1 || n % 3 === 0) {
      console.log(
        `  [${n}] view=${info.flutterView} glass=${info.glass} canvas=${info.canvas}`,
      );
    }
    if (info.flutterView || info.glass || info.canvas > 0) {
      console.log('[e2e] Flutter UI detected.');
      return info;
    }
    if (info.runMain === 'function' && Date.now() - lastForceAt > 4000) {
      const result = await tryForceDartMain(page);
      console.log(`[e2e] force start: ${result}`);
      lastForceAt = Date.now();
      await sleep(1500);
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
    return [...host.querySelectorAll('[role="button"]')]
      .map((el) => {
        const b = el.getBoundingClientRect();
        return {
          label: (el.getAttribute('aria-label') || el.textContent || '').trim(),
          x: b.x + b.width / 2,
          y: b.y + b.height / 2,
          w: b.width,
          h: b.height,
        };
      })
      .filter((b) => b.w > 2 && b.h > 2);
  });
}

export async function pageText(page) {
  return page.evaluate(() => (document.body?.innerText || '').trim());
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
    `[e2e] tap "${hit.label || labelForError}" @ ${Math.round(hit.x)},${Math.round(hit.y)}`,
  );
  await page.mouse.click(hit.x, hit.y);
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
  // Ensure playback mode for LS
  try {
    await bridgeJson('POST', '/playback/enter');
  } catch (_) {}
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
  return { folders, count, paths };
}

export async function bridgeDeletePath(path) {
  const j = await bridgeJson('POST', '/playback/delete', { path });
  if (j.success !== true) {
    throw new Error(`delete failed for ${path}: ${JSON.stringify(j)}`);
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

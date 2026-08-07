/**
 * Visible Chrome against Flutter web-server Phone Shell.
 * Connect → Record enter/exit × N (manual-equivalent path).
 *
 * Debug web-server often loads DDC but waits for DWDS before runApp.
 * Puppeteer Chrome is not Flutter's debug browser, so we call
 * window.$dartRunMain() when the UI never appears.
 */
import fs from 'node:fs';
import puppeteer from 'puppeteer-core';

const APP_URL = process.env.APP_URL || 'http://localhost:7357/';
const ITERS = Number(process.env.ITERS || 10);
const ENTER_TIMEOUT_MS = Number(process.env.ENTER_TIMEOUT_MS || 60000);
const EXIT_TIMEOUT_MS = Number(process.env.EXIT_TIMEOUT_MS || 30000);
const UI_TIMEOUT_MS = Number(process.env.UI_TIMEOUT_MS || 90000);
const PREVIEW_TIMEOUT_MS = Number(process.env.PREVIEW_TIMEOUT_MS || 60000);
/** Stay on Record after preview is visible, before tapping Back. */
const HOLD_AFTER_PREVIEW_MS = Number(process.env.HOLD_AFTER_PREVIEW_MS || 5000);
/** Stay on Home after exit, before the next round. */
const HOLD_AFTER_HOME_MS = Number(process.env.HOLD_AFTER_HOME_MS || 5000);

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

function findChrome() {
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

async function pageProbe(page) {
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

async function waitForFlutterUi(page, timeoutMs) {
  console.log('[chrome_e2e] waiting for Flutter UI (flutter-view / glass)…');
  const end = Date.now() + timeoutMs;
  let n = 0;
  let lastForceAt = 0;
  while (Date.now() < end) {
    n += 1;
    const info = await pageProbe(page);
    if (n === 1 || n % 3 === 0) {
      console.log(
        `  [${n}] view=${info.flutterView} glass=${info.glass} canvas=${info.canvas} runMain=${info.runMain}`,
      );
    }
    if (info.flutterView || info.glass || info.canvas > 0) {
      console.log('[chrome_e2e] Flutter UI detected.');
      return info;
    }
    // DDC may expose $dartRunMain before libraries are ready — retry force start.
    if (info.runMain === 'function' && Date.now() - lastForceAt > 4000) {
      const result = await tryForceDartMain(page);
      console.log(`[chrome_e2e] force start: ${result}`);
      lastForceAt = Date.now();
      await sleep(1500);
      continue;
    }
    await sleep(1000);
  }
  const last = await pageProbe(page);
  throw new Error(
    `Timeout waiting for Flutter UI. Last probe: ${JSON.stringify(last)}`,
  );
}

async function enableSemantics(page) {
  await page.evaluate(() => {
    const ph = document.querySelector('flt-semantics-placeholder');
    if (ph) {
      ph.click();
      ph.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    }
  });
}

async function listButtons(page) {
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

async function pageText(page) {
  return page.evaluate(() => (document.body?.innerText || '').trim());
}

async function tapButton(page, matcher, labelForError) {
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
    `[chrome_e2e] tap "${hit.label || labelForError}" @ ${Math.round(hit.x)},${Math.round(hit.y)}`,
  );
  await page.mouse.click(hit.x, hit.y);
  return hit;
}

async function waitUntil(page, predicate, timeoutMs, what, pollMs = 100) {
  const end = Date.now() + timeoutMs;
  let last = '';
  let n = 0;
  while (Date.now() < end) {
    n += 1;
    await enableSemantics(page);
    const buttons = await listButtons(page);
    last = buttons.map((b) => b.label || '(unlabeled)').join(' | ');
    if (n === 1 || n % 8 === 0) {
      console.log(`  wait:${what} [${n}] buttons=${last || '(none)'}`);
    }
    if (predicate(buttons)) return buttons;
    await sleep(pollMs);
  }
  throw new Error(`Timeout waiting for ${what}. Last buttons: ${last || '(none)'}`);
}

/** Home status line is exactly "Connected" (not "Disconnected" / "Connecting"). */
function isHomeConnected(text) {
  return text
    .split(/\r?\n/)
    .some((line) => line.trim() === 'Connected');
}

function isOnHome(buttons) {
  return buttons.some((b) => /record feature/i.test(b.label));
}

/**
 * After Phone Shell boots:
 * - If not connected → Connect page → Connect → Back to Home → hold 5s
 * - If already connected → hold 5s
 * Then Record rounds may start.
 */
async function ensureConnectedThenHold(page) {
  console.log('[chrome_e2e] check camera connection…');
  await enableSemantics(page);
  await waitUntil(page, isOnHome, 30000, 'Home');

  let buttons = await listButtons(page);
  const text = await pageText(page);
  const already = isHomeConnected(text);
  console.log(
    `[chrome_e2e] home status: ${already ? 'Connected' : 'not Connected'}`,
  );

  if (!already) {
    console.log('[chrome_e2e] Connect flow…');
    await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');

    await waitUntil(
      page,
      (bs) =>
        bs.some((b) => /^disconnect$/i.test(b.label)) ||
        (bs.some((b) => /^connect$/i.test(b.label)) && !isOnHome(bs)),
      20000,
      'Connect page',
    );

    buttons = await listButtons(page);
    if (!buttons.some((b) => /^disconnect$/i.test(b.label))) {
      await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
      await waitUntil(
        page,
        (bs) => bs.some((b) => /^disconnect$/i.test(b.label)),
        30000,
        'Connected',
      );
    } else {
      console.log('[chrome_e2e] Connect page already shows Disconnect');
    }

    await tapButton(page, isBackButton, 'Back');
    await waitUntil(page, isOnHome, 20000, 'Home after Connect');

    const after = await pageText(page);
    if (!isHomeConnected(after)) {
      throw new Error(
        'Connect finished but Home is still not Connected. Check camera WiFi / Bridge.',
      );
    }
    console.log('[chrome_e2e] Connect OK — Home Connected.');
  } else {
    console.log('[chrome_e2e] already Connected — skip Connect page.');
  }

  console.log(
    `[chrome_e2e] hold home ${HOLD_AFTER_HOME_MS}ms before Record…`,
  );
  await sleep(HOLD_AFTER_HOME_MS);
}

/**
 * After all Record rounds: Disconnect so the next run starts from the same state.
 */
async function disconnectCamera(page) {
  console.log('[chrome_e2e] teardown: Disconnect camera…');
  await enableSemantics(page);
  await waitUntil(page, isOnHome, 20000, 'Home before Disconnect');

  if (!isHomeConnected(await pageText(page))) {
    console.log('[chrome_e2e] Home already not Connected — skip Disconnect.');
    return;
  }

  await tapButton(page, (l) => /^connect$/i.test(l), 'Connect');
  await waitUntil(
    page,
    (bs) =>
      !isOnHome(bs) &&
      bs.some((b) => /^disconnect$/i.test(b.label) || /^connect$/i.test(b.label)),
    20000,
    'Connect page for Disconnect',
  );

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
  } else {
    console.log(
      '[chrome_e2e] Disconnect button not shown — already disconnected.',
    );
  }

  await tapButton(page, isBackButton, 'Back');
  await waitUntil(page, isOnHome, 20000, 'Home after Disconnect');
  console.log('[chrome_e2e] Disconnect done — ready for next run.');
}

function isBackButton(label, b) {
  if (/^back$/i.test(label)) return true;
  // AppBar IconButton without tooltip shows as unlabeled near the top.
  return !label && b.y < 160 && b.x < 520;
}

async function previewProbe(page) {
  return page.evaluate(() => {
    const text = (document.body?.innerText || '').replace(/\s+/g, ' ');
    const iframes = [...document.querySelectorAll('iframe')];
    const liveIframe = iframes.find((el) =>
      /8090\/live|:8090\/live|\/live/i.test(el.src || ''),
    );
    const loading =
      /Starting preview/i.test(text) ||
      /Connecting Camera/i.test(text) ||
      /Buffering/i.test(text) ||
      /Waiting for Web Media Bridge/i.test(text);
    const error =
      /Live Error/i.test(text) ||
      /Stream Error/i.test(text) ||
      /WebRTC failed/i.test(text);
    return {
      iframeCount: iframes.length,
      hasLiveIframe: !!liveIframe,
      liveSrc: liveIframe ? liveIframe.src : '',
      loading,
      error,
      textSnippet: text.slice(0, 180),
    };
  });
}

/** Wait until Record preview surface is up (iframe + not loading overlay). */
async function waitForPreviewReady(page, timeoutMs) {
  console.log('[chrome_e2e] waiting for preview…');
  const end = Date.now() + timeoutMs;
  let n = 0;
  let last = null;
  while (Date.now() < end) {
    n += 1;
    last = await previewProbe(page);
    if (n === 1 || n % 5 === 0) {
      console.log(
        `  wait:preview [${n}] iframe=${last.hasLiveIframe} loading=${last.loading} error=${last.error}`,
      );
    }
    if (last.error) {
      throw new Error(`Preview error while waiting: ${last.textSnippet}`);
    }
    if (last.hasLiveIframe && !last.loading) {
      console.log('[chrome_e2e] preview ready.');
      return last;
    }
    await sleep(400);
  }
  throw new Error(
    `Timeout waiting for preview. Last: ${JSON.stringify(last)}`,
  );
}

async function enterRecord(page) {
  const t0 = Date.now();
  await tapButton(page, (l) => /record feature/i.test(l), 'Record Feature');
  await waitUntil(
    page,
    (bs) =>
      !bs.some((b) => /record feature/i.test(b.label)) &&
      bs.some((b) => /^(rec|stop|starting)/i.test(b.label)),
    ENTER_TIMEOUT_MS,
    'Record controls',
  );
  await waitForPreviewReady(page, PREVIEW_TIMEOUT_MS);
  return Date.now() - t0;
}

async function holdPreview(page, ms) {
  console.log(`[chrome_e2e] hold preview ${ms}ms…`);
  await sleep(ms);
}

async function exitRecord(page) {
  const t0 = Date.now();
  await tapButton(page, isBackButton, 'Back');
  await waitUntil(
    page,
    (bs) => bs.some((b) => /record feature/i.test(b.label)),
    EXIT_TIMEOUT_MS,
    'Home after exit',
  );
  return Date.now() - t0;
}

async function main() {
  const chromePath = findChrome();
  console.log(`[chrome_e2e] chrome=${chromePath}`);
  console.log(`[chrome_e2e] app=${APP_URL}, ITERS=${ITERS}`);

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
      `--window-size=1280,900`,
    ],
  });

  try {
    const page = await browser.newPage();
    page.setDefaultTimeout(30000);
    console.log(`[chrome_e2e] goto ${APP_URL}`);
    await page.goto(APP_URL, {
      waitUntil: 'domcontentloaded',
      timeout: 60000,
    });
    await waitForFlutterUi(page, UI_TIMEOUT_MS);
    await sleep(800);
    await enableSemantics(page);

    const buttons = await listButtons(page);
    console.log(
      `[chrome_e2e] initial buttons: ${
        buttons.map((b) => b.label || '(unlabeled)').join(' | ') || '(none)'
      }`,
    );
    if (!buttons.length) {
      throw new Error('Flutter UI up but no semantics buttons — cannot drive UI');
    }

    await ensureConnectedThenHold(page);

    const enterMs = [];
    const exitMs = [];
    for (let i = 1; i <= ITERS; i++) {
      const enter = await enterRecord(page);
      enterMs.push(enter);
      await holdPreview(page, HOLD_AFTER_PREVIEW_MS);
      const exit = await exitRecord(page);
      exitMs.push(exit);
      console.log(`[chrome_e2e] hold home ${HOLD_AFTER_HOME_MS}ms…`);
      await sleep(HOLD_AFTER_HOME_MS);
      console.log(
        `[chrome_e2e] #${i} enter_to_preview=${enter}ms ` +
          `hold_preview=${HOLD_AFTER_PREVIEW_MS}ms exit=${exit}ms ` +
          `hold_home=${HOLD_AFTER_HOME_MS}ms`,
      );
    }

    const avg = (arr) => arr.reduce((a, b) => a + b, 0) / arr.length;
    console.log(
      `[chrome_e2e] summary rounds=${ITERS} ` +
        `enter_to_preview_avg=${avg(enterMs).toFixed(0)}ms ` +
        `hold_after_preview=${HOLD_AFTER_PREVIEW_MS}ms ` +
        `exit_avg=${avg(exitMs).toFixed(0)}ms ` +
        `hold_after_home=${HOLD_AFTER_HOME_MS}ms ` +
        `enter=[${enterMs.join(', ')}] exit=[${exitMs.join(', ')}]`,
    );

    await disconnectCamera(page);
  } finally {
    await browser.close().catch(() => {});
  }
}

main().catch((err) => {
  console.error('[chrome_e2e] FAILED:', err.message || err);
  process.exit(1);
});

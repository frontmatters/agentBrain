// SPDX-License-Identifier: Apache-2.0
// The review page in a real browser: built from the fixtures, opened from file://. Verdicts, notes,
// persistence across a reload, counter, filter, copy (and its fallback), download, clear with a
// second click, keyboard, no JavaScript, no horizontal scroll, no request outside the file, and the
// --embed build under a strict Content-Security-Policy.
//
// Needs Puppeteer: PUPPETEER_MODULE=/path/to/node_modules/puppeteer node --test test/
// Without it every test here is skipped, with that reason. RL_SHOTS=<dir> also writes screenshots
// at 1280 and 390, light and dark, with a few items answered.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { createRequire } from 'node:module';
import { spawnSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const SKILL = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const skip = process.env.PUPPETEER_MODULE ? false : 'PUPPETEER_MODULE is not set; skipping the browser tests';
const ID = 'rl-2026-11-19-bakkerij';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'review-list-browser-'));
const build = (args) => {
  const r = spawnSync(process.execPath, [path.join(SKILL, 'build.mjs'), ...args], { encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
};

let browser;
let nlUrl;
let enUrl;

before(async () => {
  if (skip) return;
  build([path.join(SKILL, 'test/fixtures/checklist-nl.md'), '--out', path.join(dir, 'nl.html'), '--lang', 'nl', '--id', ID, '--send-to', 'info@example.org']);
  build([path.join(SKILL, 'test/fixtures/checklist-en.md'), '--out', path.join(dir, 'en.html'), '--lang', 'en', '--id', 'rl-2026-11-19-northfield']);
  nlUrl = pathToFileURL(path.join(dir, 'nl.html')).href;
  enUrl = pathToFileURL(path.join(dir, 'en.html')).href;
  const puppeteer = createRequire(import.meta.url)(process.env.PUPPETEER_MODULE);
  browser = await puppeteer.launch({ headless: true, args: ['--no-sandbox'] });
});
after(async () => { await browser?.close(); });

/** A fresh context per test, so localStorage starts empty; a reload in the same page keeps it. */
async function open(url = nlUrl, { width = 1280, height = 900, theme = 'light', js = true } = {}) {
  const ctx = await browser.createBrowserContext();
  const page = await ctx.newPage();
  await page.setViewport({ width, height });
  await page.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: theme }]);
  if (!js) await page.setJavaScriptEnabled(false);
  const log = { errors: [], away: [] };
  page.on('console', (m) => { if (m.type() === 'error') log.errors.push(m.text()); });
  page.on('pageerror', (e) => log.errors.push(String(e)));
  page.on('request', (r) => { if (!/^(file|data|blob):/.test(r.url())) log.away.push(r.url()); });
  await page.goto(url, { waitUntil: 'load' });
  return { page, log, close: () => ctx.close() };
}

const ids = (page) => page.$$eval('li[data-rl-item]', (e) => e.map((x) => x.dataset.rlItem));
const plainIds = (page) => page.$$eval('li[data-rl-item]:not([data-ask-note])', (e) => e.map((x) => x.dataset.rlItem));
const pressed = (page, id) => page.$$eval(`li[data-rl-item="${id}"] .rl-pill`, (bs) => bs.filter((b) => b.getAttribute('aria-pressed') === 'true').map((b) => b.textContent));
const clickPill = async (page, id, label) => {
  const h = await page.evaluateHandle((i, l) => [...document.querySelectorAll(`li[data-rl-item="${i}"] .rl-pill`)].find((b) => b.textContent === l), id, label);
  await h.asElement().click();
};
const clickText = async (page, selector, text) => {
  const h = await page.evaluateHandle((s, t) => [...document.querySelectorAll(s)].find((b) => b.textContent === t && !b.hidden), selector, text);
  assert.ok(h.asElement(), `no ${selector} with text "${text}"`);
  await h.asElement().click();
};
const noteOpen = (page, id) => page.$eval(`li[data-rl-item="${id}"] .rl-note`, (e) => !e.hidden);
const counter = (page) => page.$eval('.rl-count', (e) => e.textContent);
const shown = (page) => page.$$eval('li[data-rl-item]', (e) => e.filter((x) => !x.hidden).length);

async function answerTwo(page) {
  const [a, b] = await plainIds(page);
  await clickPill(page, a, 'Klopt niet');
  await page.type(`li[data-rl-item="${a}"] textarea`, 'Het is nummer 3.');
  await clickPill(page, b, 'Klopt');
  return { a, b };
}

test('every item is enhanced: one pill per verdict in a labelled group, 44 px targets, nothing leaves the file', { skip }, async () => {
  const { page, log, close } = await open();
  try {
    assert.equal(await page.$$eval('li[data-rl-item]', (e) => e.length), 9);
    assert.equal(await page.$$eval('li[data-rl-item] .rl-pills[role="group"]', (e) => e.length), 9);
    assert.deepEqual(await page.$eval('li[data-rl-item] .rl-pills', (g) => [...g.querySelectorAll('button')].map((b) => b.textContent)), ['Klopt', 'Klopt niet', 'Weet ik niet']);
    assert.ok(await page.$$eval('li[data-rl-item] .rl-pills', (gs) => gs.every((g) => document.getElementById(g.getAttribute('aria-labelledby'))?.textContent.length > 10)), 'every group is labelled by its item text');
    assert.equal(await counter(page), '0 van 9 beantwoord');
    assert.equal(await page.$eval('.rl-count', (e) => e.getAttribute('aria-live')), 'polite');
    const heights = await page.$$eval('.rl-pill, .rl-btn, .rl-link, .rl-theme button', (e) => e.filter((x) => x.offsetParent).map((x) => x.getBoundingClientRect().height));
    assert.ok(heights.every((h) => h >= 44), `tap targets ${Math.min(...heights)}`);
    assert.equal(await page.$eval('html', (e) => e.dataset.pageId), ID);
    assert.deepEqual(log.errors, [], 'no console errors (a CSP refusal would show here)');
    assert.deepEqual(log.away, []);
  } finally { await close(); }
});

test('ask-note items start open; "Klopt niet" and "Weet ik niet" open the note, a second click clears the verdict', { skip }, async () => {
  const { page, close } = await open();
  try {
    const ask = await page.$eval('li[data-rl-item][data-ask-note="1"]', (e) => e.dataset.rlItem);
    assert.equal(await noteOpen(page, ask), true);
    const [id, other] = await plainIds(page);
    assert.equal(await noteOpen(page, id), false);
    await clickPill(page, id, 'Klopt');
    assert.equal(await noteOpen(page, id), false);
    await clickPill(page, id, 'Klopt niet');
    assert.equal(await noteOpen(page, id), true);
    assert.deepEqual(await pressed(page, id), ['Klopt niet']);
    await clickPill(page, id, 'Klopt niet');
    assert.deepEqual(await pressed(page, id), []);
    assert.equal(await noteOpen(page, id), false);
    await clickPill(page, id, 'Weet ik niet');
    assert.equal(await noteOpen(page, id), true);
    await clickText(page, `li[data-rl-item="${other}"] .rl-link`, 'Notitie toevoegen');
    assert.equal(await noteOpen(page, other), true);
    assert.equal(await page.evaluate(() => document.activeElement.tagName), 'TEXTAREA');
  } finally { await close(); }
});

test('answers survive a reload, stored under rl:<page-id> as { verdict, note, at }; the note grows', { skip }, async () => {
  const { page, close } = await open();
  try {
    const { a, b } = await answerTwo(page);
    assert.equal(await counter(page), '2 van 9 beantwoord');
    const stored = JSON.parse(await page.evaluate((k) => localStorage.getItem(k), `rl:${ID}`));
    assert.equal(stored[a].verdict, 'no');
    assert.equal(stored[a].note, 'Het is nummer 3.');
    assert.equal(stored[b].verdict, 'yes');
    assert.ok(!Number.isNaN(Date.parse(stored[a].at)));
    const sel = `li[data-rl-item="${a}"] textarea`;
    const h1 = await page.$eval(sel, (t) => t.getBoundingClientRect().height);
    await page.type(sel, '\nregel twee\nregel drie\nregel vier\nregel vijf');
    assert.ok(await page.$eval(sel, (t) => t.getBoundingClientRect().height) > h1 + 30, 'the note grows');
    await page.reload({ waitUntil: 'load' });
    assert.deepEqual(await pressed(page, a), ['Klopt niet']);
    assert.deepEqual(await pressed(page, b), ['Klopt']);
    assert.match(await page.$eval(sel, (t) => t.value), /^Het is nummer 3\.\nregel twee/);
    assert.equal(await counter(page), '2 van 9 beantwoord');
  } finally { await close(); }
});

test('the filter shows all, open or answered items, on a click; empty headings hide', { skip }, async () => {
  const { page, close } = await open();
  try {
    await answerTwo(page);
    await clickText(page, '.rl-filter .rl-pill', 'Beantwoord');
    assert.equal(await shown(page), 2);
    assert.equal(await counter(page), '2 van 9 beantwoord, 2 getoond');
    assert.ok(await page.$$eval('.rl-list h2, .rl-list h3', (h) => h.some((x) => x.hidden)), 'a heading without visible items hides');
    await clickText(page, '.rl-filter .rl-pill', 'Nog open');
    assert.equal(await shown(page), 7);
    const third = (await plainIds(page))[2];
    await clickPill(page, third, 'Klopt');
    assert.equal(await shown(page), 7, 'answering inside the filter does not hide the item at once');
    assert.equal(await counter(page), '3 van 9 beantwoord, 7 getoond');
    await clickText(page, '.rl-filter .rl-pill', 'Alle');
    assert.equal(await shown(page), 9);
  } finally { await close(); }
});

test('copy hands over the export: page id, file, items with their ids, verdicts, notes, "nog open"', { skip }, async () => {
  const { page, close } = await open();
  try {
    const { a } = await answerTwo(page);
    await page.evaluate(() => { window.__copied = null; navigator.clipboard.writeText = async (t) => { window.__copied = t; }; });
    await clickText(page, '.rl-handback--end button', 'Kopieer als tekst');
    await page.waitForFunction(() => window.__copied);
    const md = await page.evaluate(() => window.__copied);
    assert.match(md, /^# Wat de website over u zegt: graag bevestigen of corrigeren\n\nPagina: rl-2026-11-19-bakkerij \(nl\.html\)\nDatum: \d{1,2} \w+ 20\d\d\n2 van 9 beantwoord\n/);
    assert.match(md, new RegExp(`^- Klopt niet: .* \`${a}\`\\n {2}Toelichting: Het is nummer 3\\.$`, 'm'));
    assert.equal((md.match(/^- (Klopt|Klopt niet|Weet ik niet|nog open): .* `[0-9a-f-]+`$/gm) || []).length, 9);
    assert.match(await page.$eval('.rl-handback--end .rl-handback__status', (e) => e.textContent), /gekopieerd/);
  } finally { await close(); }
});

test('when the clipboard is refused the text is selected in a visible textarea', { skip }, async () => {
  const { page, close } = await open();
  try {
    await answerTwo(page);
    await page.evaluate(() => { navigator.clipboard.writeText = () => Promise.reject(new Error('refused')); });
    await clickText(page, '.rl-handback--top button', 'Kopieer als tekst');
    await page.waitForFunction(() => !document.querySelector('.rl-handback--top .rl-handback__fallback').hidden);
    const info = await page.$eval('.rl-handback--top .rl-handback__fallback', (t) => ({ value: t.value, all: t.selectionEnd - t.selectionStart === t.value.length }));
    assert.match(info.value, /Toelichting: Het is nummer 3\./);
    assert.ok(info.all, 'the whole text is selected');
  } finally { await close(); }
});

test('download hands a .md and a .json to an anchor; read.mjs prints the same markdown from the .json', { skip }, async () => {
  const { page, close } = await open();
  try {
    const { a } = await answerTwo(page);
    await page.evaluate(() => {
      window.__dl = [];
      const urls = new Map();
      const create = URL.createObjectURL.bind(URL);
      URL.createObjectURL = (blob) => { const u = create(blob); urls.set(u, blob); return u; };
      HTMLAnchorElement.prototype.click = function click() { window.__dl.push({ href: this.href, name: this.download, blob: urls.get(this.href) }); };
    });
    await clickText(page, '.rl-handback--end button', 'Download als bestand');
    await page.waitForFunction(() => window.__dl.length === 2);
    const files = await page.evaluate(async () => Promise.all(window.__dl.map(async (d) => ({ name: d.name, blob: d.href.startsWith('blob:'), text: await d.blob.text() }))));
    assert.match(files[0].name, /^rl-2026-11-19-bakkerij\.answers-\d{4}-\d{2}-\d{2}\.md$/);
    assert.match(files[1].name, /^rl-2026-11-19-bakkerij\.answers-\d{4}-\d{2}-\d{2}\.json$/);
    assert.ok(files.every((f) => f.blob));
    const json = JSON.parse(files[1].text);
    assert.equal(json.pageId, ID);
    assert.equal(json.groups.flatMap((g) => g.items).find((i) => i.id === a).verdict, 'no');
    const answers = path.join(dir, files[1].name);
    fs.writeFileSync(answers, files[1].text);
    const r = spawnSync(process.execPath, [path.join(SKILL, 'read.mjs'), answers], { encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout, files[0].text, 'read.mjs prints exactly what the page downloaded');
  } finally { await close(); }
});

test('clear needs a second click within 5 s, then empties everything; it disarms by itself', { skip }, async () => {
  const { page, close } = await open();
  try {
    const { a } = await answerTwo(page);
    await clickText(page, '.rl-handback--end .rl-wipe', 'Alles wissen');
    assert.equal(await counter(page), '2 van 9 beantwoord', 'one click changes nothing');
    assert.equal(await page.$eval('.rl-handback--end .rl-wipe', (e) => e.textContent), 'Zeker weten? Nog eens klikken');
    await page.waitForFunction(() => document.querySelector('.rl-handback--end .rl-wipe').textContent === 'Alles wissen', { timeout: 7000 });
    await clickText(page, '.rl-handback--end .rl-wipe', 'Alles wissen');
    await clickText(page, '.rl-handback--end .rl-wipe', 'Zeker weten? Nog eens klikken');
    assert.equal(await counter(page), '0 van 9 beantwoord');
    assert.deepEqual(await pressed(page, a), []);
    assert.equal(await page.$eval(`li[data-rl-item="${a}"] textarea`, (t) => t.value), '');
    assert.equal(await page.evaluate((k) => localStorage.getItem(k), `rl:${ID}`), '{}');
    assert.match(await page.$eval('.rl-handback--end .rl-handback__status', (e) => e.textContent), /gewist/);
  } finally { await close(); }
});

test('keyboard only: Tab moves between pills, Space chooses, the focus ring shows', { skip }, async () => {
  const { page, close } = await open();
  try {
    const [id] = await ids(page);
    await page.$eval(`li[data-rl-item="${id}"] .rl-pill`, (b) => b.focus());
    await page.keyboard.press('Tab');
    await page.keyboard.press('Space');
    assert.deepEqual(await pressed(page, id), ['Klopt niet']);
    assert.equal(await page.evaluate(() => getComputedStyle(document.activeElement).outlineStyle), 'solid');
  } finally { await close(); }
});

test('the theme switch stamps <html data-theme> and remembers it under rl:<page-id>-theme', { skip }, async () => {
  const { page, close } = await open();
  try {
    await page.click('button[data-theme-choice="dark"]');
    assert.equal(await page.$eval('html', (e) => e.dataset.theme), 'dark');
    assert.equal(await page.evaluate(() => getComputedStyle(document.body).backgroundColor), 'rgb(22, 23, 26)');
    await page.reload({ waitUntil: 'load' });
    assert.equal(await page.$eval('html', (e) => e.dataset.theme), 'dark');
    assert.equal(await page.$eval('button[data-theme-choice="dark"]', (b) => b.getAttribute('aria-pressed')), 'true');
    await page.click('button[data-theme-choice="auto"]');
    assert.equal(await page.$eval('html', (e) => e.getAttribute('data-theme')), null);
    assert.equal(await page.evaluate((k) => localStorage.getItem(k), `rl:${ID}-theme`), 'auto');
  } finally { await close(); }
});

test('without JavaScript the list is the plain checklist', { skip }, async () => {
  const { page, close } = await open(nlUrl, { js: false });
  try {
    assert.equal(await page.$$eval('li[data-rl-item]', (e) => e.length), 9);
    for (const sel of ['li[data-rl-item] button', 'li[data-rl-item] textarea', '.rl-count', '.rl-handback']) assert.equal(await page.$$eval(sel, (e) => e.length), 0, sel);
    assert.equal(await page.$eval('li[data-rl-item]', (e) => getComputedStyle(e, '::before').content), '""', 'the CSS square is there');
  } finally { await close(); }
});

test('English page: Yes / No / Unsure and English chrome', { skip }, async () => {
  const { page, log, close } = await open(enUrl);
  try {
    assert.deepEqual(await page.$eval('li[data-rl-item] .rl-pills', (g) => [...g.querySelectorAll('button')].map((b) => b.textContent)), ['Yes', 'No', 'Unsure']);
    assert.equal(await counter(page), '0 of 5 answered');
    assert.deepEqual(await page.$$eval('.rl-filter .rl-pill', (e) => e.map((x) => x.textContent)), ['All', 'Still open', 'Answered']);
    assert.match(await page.$eval('.rl-handback__mail', (e) => e.textContent), /whoever sent you this page/);
    assert.deepEqual(log.errors, []);
  } finally { await close(); }
});

for (const width of [390, 768, 1280]) {
  for (const theme of ['light', 'dark']) {
    test(`no horizontal scroll at ${width} (${theme}) with answers and an open note`, { skip }, async () => {
      const { page, close } = await open(nlUrl, { width, height: 844, theme });
      try {
        await answerTwo(page);
        assert.ok(await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth) <= 0);
        if (process.env.RL_SHOTS && width !== 768) {
          fs.mkdirSync(process.env.RL_SHOTS, { recursive: true });
          const [, , c] = await plainIds(page);
          await clickPill(page, c, 'Weet ik niet');
          await page.evaluate(() => Promise.all(document.getAnimations().map((x) => x.finished.catch(() => {}))));   // no half-filled pills in the picture
          const top = await page.$eval('.rl-list h2:nth-of-type(2)', (e) => e.getBoundingClientRect().top + window.scrollY - 24);
          await page.screenshot({ path: path.join(process.env.RL_SHOTS, `review-list-${width}-${theme}-items.png`), captureBeyondViewport: true, clip: { x: 0, y: top, width, height: width > 600 ? 900 : 1400 } });
          await page.screenshot({ path: path.join(process.env.RL_SHOTS, `review-list-${width}-${theme}-top.png`) });
        }
      } finally { await close(); }
    });
  }
}

test('--embed under a strict CSP (script-src \'self\'; style-src \'self\'): works, no errors', { skip }, async () => {
  const site = fs.mkdtempSync(path.join(os.tmpdir(), 'review-list-host-'));
  build([path.join(SKILL, 'test/fixtures/checklist-nl.md'), '--out', path.join(site, 'claims.html'), '--lang', 'nl', '--id', ID, '--embed']);
  const frag = fs.readFileSync(path.join(site, 'claims.fragment.html'), 'utf8');
  fs.writeFileSync(path.join(site, 'index.html'), `<!doctype html><html lang="nl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Host</title><link rel="stylesheet" href="claims.css"><link rel="stylesheet" href="host.css"><script src="claims.js" defer></script></head><body><main>${frag}</main></body></html>`);
  // A host maps its own tokens once; here a made-up host palette.
  fs.writeFileSync(path.join(site, 'host.css'), ':root { --host-ink: #3a2240; } .rl { --rl-accent: var(--host-ink); --rl-radius: 2px; }');
  const server = http.createServer((req, res) => {
    const f = path.join(site, path.normalize(decodeURIComponent(new URL(req.url, 'http://x').pathname)).replace(/^\/+$/, 'index.html'));
    if (!f.startsWith(site) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
    const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css' }[path.extname(f)] || 'application/octet-stream';
    res.writeHead(200, { 'Content-Type': `${type}; charset=utf-8`, 'Content-Security-Policy': "default-src 'none'; script-src 'self'; style-src 'self'; base-uri 'none'" });
    fs.createReadStream(f).pipe(res);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const { page, log, close } = await open(`http://127.0.0.1:${server.address().port}/index.html`);
  try {
    assert.equal(await page.$$eval('li[data-rl-item] .rl-pill', (e) => e.length), 27);
    const [, b] = await plainIds(page);
    await clickPill(page, b, 'Klopt niet');
    assert.equal(await noteOpen(page, b), true);
    assert.equal(await counter(page), '1 van 9 beantwoord');
    await page.evaluate(() => Promise.all(document.getAnimations().map((x) => x.finished.catch(() => {}))));
    assert.equal(await page.$eval(`li[data-rl-item="${b}"] .rl-pill[aria-pressed="true"]`, (e) => getComputedStyle(e).backgroundColor), 'rgb(58, 34, 64)', 'the host token reaches the pill');
    assert.equal(await page.$$eval('[data-theme-choice]', (e) => e.length), 0, 'embedded, the host owns the theme');
    assert.deepEqual(log.errors, [], 'no CSP refusal');
  } finally { await close(); server.close(); }
});

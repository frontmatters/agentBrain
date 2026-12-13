// Headless render check for a decision page. Usage:
//   node check.mjs <page.html> [--out <dir>] [--no-live]
// Prints radios per decision, fails (exit 1) on horizontal scroll or clipped
// card/table text, on a missing three-state theme switch, on a missing page note field, and on a page that
// shows no done button ("Process my answers") when served live; writes a
// screenshot per h2 into --out (default: next to the page under .check/).
// --no-live skips the live check (it starts serve.mjs on the page's folder for
// a moment, or reuses the one already running). Playwright is resolved from
// PLAYWRIGHT_DIR or from the current directory's node_modules.
import { resolve, dirname, join } from 'node:path';
import { mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const args = process.argv.slice(2);
const page = args.find((a) => !a.startsWith('--'));
if (!page) { console.error('usage: node check.mjs <page.html> [--out <dir>]'); process.exit(2); }
const outIdx = args.indexOf('--out');
const out = outIdx >= 0 ? args[outIdx + 1] : join(dirname(resolve(page)), '.check');
mkdirSync(out, { recursive: true });

const require = createRequire(join(process.cwd(), 'package.json'));
const pwDir = process.env.PLAYWRIGHT_DIR ?? dirname(require.resolve('playwright/package.json'));
const { chromium } = await import(join(pwDir, 'index.mjs'));

const browser = await chromium.launch();
const p = await browser.newPage({ viewport: { width: 1280, height: 900 } });
await p.goto('file://' + resolve(page)); await p.waitForTimeout(300);
// A page without an id hands back answers that name no page.
const pageId = await p.evaluate(() => document.documentElement.dataset.pageId || '');
if (!/^dp-\d{4}-\d{2}-\d{2}-[a-z0-9-]+$/.test(pageId) || pageId.includes('YYYY')) {
  console.error(`FAIL: no page id (<html data-page-id="dp-YYYY-MM-DD-slug">), got "${pageId}"`);
  process.exitCode = 1;
} else console.log(`page id: ${pageId}`);
const info = await p.evaluate(() => {
  // Two templates, two idioms. The option page groups radios in .choice with
  // a data-decision title and cards in .option; the register page puts each
  // decision in an <article data-titel> with .optie labels. Detect which one
  // the page uses and count that shape; counting the other one reports zero
  // decisions on a page that has them.
  const kind = document.querySelector('article[data-titel]') ? 'register' : 'option';
  const per = kind === 'register'
    ? [...document.querySelectorAll('article[data-titel]')].map((a) =>
        a.dataset.titel + ': ' + a.querySelectorAll('input[type=radio]').length)
    : [...document.querySelectorAll('.choice')].map((k) =>
        k.dataset.decision + ': ' + k.querySelectorAll('input[type=radio]').length);
  const optSel = kind === 'register' ? '.optie' : '.option';
  const wide = document.documentElement.scrollWidth > document.documentElement.clientWidth;
  const clipped = [...document.querySelectorAll(optSel + ', .compare td, .compare th, .uit td')]
    .filter((e) => e.scrollWidth > e.clientWidth + 1).length;
  // A decision with no radios, or a title that came back undefined, means the
  // markup broke (an unescaped quote in data-titel truncates the attribute).
  const broken = per.filter((r) => r.startsWith('undefined') || r.endsWith(': 0'));
  // The theme switch is a house rule for every page.
  const themes = [...document.querySelectorAll('button[data-thema]')].map((b) => b.dataset.thema).sort().join(',');
  // The page note: one free field for open points under the last question.
  // Provenance: an advice card without a measured, calculated or
  // estimated label reads as fact whether it is one or not.
  const advice = [...document.querySelectorAll('.option.advice')];
  const unlabelled = advice.filter((c) => !c.querySelector('.prov')).map((c) => (c.closest('section')?.querySelector('h2')?.textContent || '?').trim());
  const provenance = { measured: document.querySelectorAll('.prov.measured').length, calculated: document.querySelectorAll('.prov.calculated').length, estimated: document.querySelectorAll('.prov.estimated').length };
  return { kind, per, provenance, unlabelled, themeSwitch: themes === 'auto,dark,light', pageNote: !!document.getElementById('page-note-text'), options: document.querySelectorAll(optSel).length,
           tables: document.querySelectorAll('.compare').length, wide, clipped, broken,
           height: document.documentElement.scrollHeight };
});
console.log(JSON.stringify(info, null, 1));
const heads = await p.locator('h2').all();
for (const [i, h] of heads.entries()) { await h.scrollIntoViewIfNeeded(); await p.screenshot({ path: join(out, `section-${i + 1}.png`) }); }
await p.screenshot({ path: join(out, 'page.png'), fullPage: true });
// Live mode: the done button only exists when serve.mjs serves the page, so serve it for a
// moment and look. A page built from an old template has no done button and fails here.
let liveDone = null;
if (!args.includes('--no-live') && /^dp-\d{4}-\d{2}-\d{2}-[a-z0-9-]+$/.test(pageId) && !pageId.includes('YYYY')) {
  const srv = spawn(process.execPath, [join(dirname(fileURLToPath(import.meta.url)), 'serve.mjs'), resolve(page)], { stdio: ['ignore', 'pipe', 'pipe'] });
  try {
    const start = await new Promise((ok, no) => { let o = ''; srv.stdout.on('data', (c) => { o += c; const n = o.indexOf('\n'); if (n >= 0) ok(JSON.parse(o.slice(0, n))); }); srv.on('exit', (c) => no(new Error('serve.mjs exited ' + c))); setTimeout(() => no(new Error('serve.mjs did not start')), 5000); });
    const lp = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    await lp.goto(start.url);
    await lp.waitForSelector('#live[data-stand="live"]', { timeout: 4000 }).catch(() => {});
    liveDone = await lp.evaluate(() => { const b = document.getElementById('done'); return b ? b.textContent.trim() : ''; });
    console.log(`live done button: ${liveDone ? JSON.stringify(liveDone) : 'MISSING'}`);
    if (start.reused) srv.kill('SIGTERM');   // the running server stays; this child only printed its line
  } catch (e) { console.error(`live check: ${e.message}`); liveDone = ''; }
  finally { try { srv.kill('SIGTERM'); } catch {} }
}
await browser.close();
if (!info.themeSwitch) { console.error('FAIL: no three-state theme switch (button[data-thema] auto/light/dark)'); process.exit(1); }
if (!info.pageNote) { console.error('FAIL: no page note field (#page-note-text); the page is not built from the current template'); process.exit(1); }
if (liveDone === '') { console.error('FAIL: no done button (#done) in live mode; the page is not built from the current template'); process.exit(1); }
if (info.per.length === 0) { console.error('FAIL: no decisions found — wrong template idiom, or the page did not render'); process.exit(1); }
if (info.broken.length) { console.error('FAIL: decision with no options or an unreadable title: ' + info.broken.join(', ')); process.exit(1); }
if (info.kind === 'option' && info.unlabelled.length) { console.error('FAIL: advice without a provenance label (measured/calculated/estimated): ' + info.unlabelled.join(' | ')); process.exit(1); }
if (info.wide || info.clipped) { console.error('FAIL: horizontal scroll or clipped text'); process.exit(1); }

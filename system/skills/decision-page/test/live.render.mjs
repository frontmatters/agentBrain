// SPDX-License-Identifier: Apache-2.0
// Render check for live mode, in a real browser: both templates load through
// serve.mjs, a click lands in the answers file, --read prints what the copy
// button copies, a fresh browser gets its answers back from the server, and a
// file:// page stays the static page it always was.
//
//   node test/live.render.mjs [--shots <dir>] [--proxy-port 8445]
//
// --shots       also write toolbar screenshots: live and static, light and dark, 390 and 1280.
// --proxy-port  also run the click round trip behind `tailscale serve --https=<port>`
//               (an HTTPS origin, where a ws:// URL would be blocked as mixed content),
//               and turn that port off again afterwards.
// Playwright is resolved like check.mjs: PLAYWRIGHT_DIR, else the current directory.
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync, execFile } from 'node:child_process';
import { createRequire } from 'node:module';
import { makePages, makeRoundsPages, start, run, until, OPTION_ID, REGISTER_ID, ROUNDS_OPTION_ID, ROUNDS_REGISTER_ID, SKILL } from './fixture.mjs';

const args = process.argv.slice(2);
const opt = (n) => { const i = args.indexOf(n); return i >= 0 ? args[i + 1] : null; };
const shots = opt('--shots'), proxyPort = opt('--proxy-port');

const require = createRequire(path.join(process.cwd(), 'package.json'));
const pwDir = process.env.PLAYWRIGHT_DIR ?? path.dirname(require.resolve('playwright/package.json'));
const { chromium } = await import(path.join(pwDir, 'index.mjs'));

let pass = 0, fail = 0;
const check = async (name, fn) => {
  try { await fn(); pass++; console.log(`  ok: ${name}`); } catch (e) { fail++; console.log(`  FAIL: ${name}\n      ${String(e.message || e).split('\n')[0]}`); }
};
const eq = (a, b, m) => { if (a !== b) throw new Error(`${m}: expected ${JSON.stringify(b)}, got ${JSON.stringify(a)}`); };
const snapOf = (dir, id) => { try { return JSON.parse(fs.readFileSync(path.join(dir, id + '.answers.json'), 'utf8')); } catch { return null; } };

const dir = makePages('en');
const browser = await chromium.launch();
let srv, rd;
try {
  srv = await start([dir]);
  const url = (f) => srv.info.base + f;

  // ---- option page ------------------------------------------------------
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  await ctx.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: srv.info.base.replace(/\/$/, '') });
  const p = await ctx.newPage();
  p.on('dialog', (d) => d.accept());
  const sockets = [];
  p.on('websocket', (w) => sockets.push(w.url()));
  await p.goto(url('option.html'));

  await check('option page detects live mode and says so', async () => {
    await p.waitForSelector('#live[data-stand="live"]', { timeout: 4000 });
    eq(await p.textContent('#live'), 'Live: your choices go straight to the agent', 'status');
  });
  await check('the done button reads "Process my answers" with its hint (en)', async () => {
    await p.waitForSelector('#done');
    eq(await p.textContent('#done'), 'Process my answers', 'label');
    eq(await p.textContent('#done-hint'), 'I process your choices and notes. New questions come back as the next round, under the question they came from.', 'hint');
  });
  await check('a click and a remark land in the answers file', async () => {
    await p.check('.choice input[type=radio] >> nth=1');
    await p.fill('.choice input[type=text]', 'go with B');
    const s = await until(() => { const x = snapOf(dir, OPTION_ID); return x?.decisions[0]?.note === 'go with B' && x; });
    eq(s.decisions[0].choice, 'B: the proposal', 'choice');
    eq(s.decisions[0].id, 'd1', 'id');
    eq(s.decisions[0].question, '1. DECISION_TITLE', 'question');
    eq(s.kind, 'option', 'kind');
    // A page without rounds posts the shape it always posted: no round, no parent.
    eq(Object.keys(s.decisions[0]).sort().join(','), 'choice,id,label,note,question', 'row fields');
    if (fs.readFileSync(path.join(dir, OPTION_ID + '.answers.jsonl'), 'utf8').trim().split('\n').length > 3) throw new Error('debounce did not hold: one line per keystroke');
    await p.waitForSelector('#live[data-stand="live"]');
    if (!/saved for the agent/.test(await p.textContent('#live'))) throw new Error('status did not confirm the save');
  });
  await check('--read prints exactly what the copy button copies', async () => {
    await p.click('#copy');
    const clip = await p.evaluate(() => navigator.clipboard.readText());
    const r = await run(['--read', path.join(dir, 'option.html')]);
    eq(r.out, clip, '--read vs clipboard');
    if (!clip.includes('page: `' + path.join(dir, 'option.html') + '`')) throw new Error('export does not carry the real file path in live mode');
  });
  await check('the page shows "received by the agent" after --read', async () => {
    await p.waitForSelector('#live[data-stand="ontvangen"]', { timeout: 4000 });
    if (!/^Received by the agent/.test(await p.textContent('#live'))) throw new Error('wrong text');
  });
  await check('a fresh browser (new origin storage) gets the answers back from the server', async () => {
    const c2 = await browser.newContext(); const p2 = await c2.newPage();
    await p2.goto(url('option.html'));
    await p2.waitForSelector('#live[data-stand="live"]');
    await p2.waitForFunction(() => document.querySelectorAll('.choice input[type=radio]')[1].checked, null, { timeout: 4000 });
    eq(await p2.inputValue('.choice input[type=text]'), 'go with B', 'remark');
    await c2.close();
  });
  await check('editing the page on disk reloads it, and the choice survives', async () => {
    await p.evaluate(() => { window.__voor = 1; });
    fs.appendFileSync(path.join(dir, 'option.html'), '\n<!-- edited -->\n');
    await p.waitForFunction(() => !window.__voor, null, { timeout: 5000 });
    await p.waitForSelector('#live[data-stand="live"]');
    if (!(await p.isChecked('.choice input[type=radio] >> nth=1'))) throw new Error('choice lost on reload');
  });
  await check('no WebSocket is ever opened', async () => { eq(sockets.length, 0, 'websockets'); });
  // The page note: open points that belong to no question.
  await check('option: the page note lands in the answers file and in the export', async () => {
    await p.fill('#page-note-text', 'also ask about the cross');
    const s = await until(() => { const x = snapOf(dir, OPTION_ID); return x?.pageNote === 'also ask about the cross' && x; });
    if (!s.markdown.includes('## Other open points') || !s.markdown.includes('also ask about the cross')) throw new Error('page note missing from the export');
  });

  // ---- register page ------------------------------------------------------
  let r = await ctx.newPage();
  await r.goto(url('register.html'));
  // A second tab, opened now and then left alone: it holds the state from before any choice.
  const r2 = await ctx.newPage();
  await r2.goto(url('register.html'));
  await check('register page detects live mode', async () => {
    await r.waitForSelector('#live[data-stand="live"]', { timeout: 4000 });
    eq(await r.textContent('#live'), 'Live: your choices go straight to the agent', 'status');
  });
  await check('register: a note without a choice counts as answered, not open', async () => {
    await r.fill('textarea[data-notitie]', 'already done last week');
    const s = await until(() => { const x = snapOf(dir, REGISTER_ID); return x?.decisions[0]?.note === 'already done last week' && x; });
    if (!s.markdown.includes('choice: NOTE ONLY')) throw new Error('export: ' + s.markdown);
    eq(await r.evaluate(() => document.querySelector('article[data-id]').classList.contains('beantwoord')), true, 'answered class');
    await r.click('.filter button[data-filter="open"]');
    eq(await r.evaluate(() => document.querySelector('article[data-id]').hidden), true, 'hidden under Open');
    await r.click('.filter button[data-filter="alles"]');
  });
  await check('register: choice label and multi-line note land in the answers file', async () => {
    await r.check('article input[type=radio] >> nth=0');
    await r.fill('textarea[data-notitie]', 'first line\nsecond line');
    const s = await until(() => { const x = snapOf(dir, REGISTER_ID); return x?.decisions[0]?.note === 'first line\nsecond line' && x; });
    eq(s.decisions[0].choice, 'o0', 'choice'); eq(s.decisions[0].label, 'short label for the export', 'label'); eq(s.kind, 'register', 'kind');
    eq(Object.keys(s.decisions[0]).sort().join(','), 'choice,id,label,note,question', 'row fields');
    eq(await r.textContent('#done'), 'Process my answers', 'register done label');
    const md = (await run(['--read', path.join(dir, 'register.html')])).out;
    if (!md.includes('choice: short label for the export') || !md.includes('note: first line')) throw new Error('register markdown: ' + md);
  });

  // ---- "I'm done" on the page ---------------------------------------------
  await check('register: the page note lands in the answers file', async () => {
    await r.fill('#page-note-text', 'one more thing\non two lines');
    const x = await until(() => { const y = snapOf(dir, REGISTER_ID); return y?.pageNote === 'one more thing\non two lines' && y; });
    if (!x.markdown.includes('## Other open points')) throw new Error('page note missing from the register export');
  });
  await check("option: \"I'm done\" marks the answers done, a later change clears it", async () => {
    await p.click('#done');
    const s = await until(() => { const x = snapOf(dir, OPTION_ID); return x?.done === true && x; });
    eq(s.decisions[0].choice, 'B: the proposal', 'choice kept');
    // Wait for the text, not the state: the state is already "live" from the save before the click.
    await p.waitForFunction(() => /Marked done/.test(document.getElementById('live').textContent), null, { timeout: 4000 }).catch(() => {});
    if (!/Marked done/.test(await p.textContent('#live'))) throw new Error('status did not say done');
    if (!(await p.isDisabled('#done'))) throw new Error('button stayed enabled after done');
    await p.fill('.choice input[type=text]', 'go with B, after all');
    await until(() => snapOf(dir, OPTION_ID)?.done === false);
    if (await p.isDisabled('#done')) throw new Error('button stayed disabled after a change');
  });
  await check("register: \"I'm done\" marks the answers done", async () => {
    await r.click('#done');
    await until(() => snapOf(dir, REGISTER_ID)?.done === true);
  });

  // ---- a forgotten tab -------------------------------------------------------
  // A second tab of the same page sits open, untouched. When the server comes back it must not
  // post its old state over the finished round.
  await check('a reconnecting tab without changes does not overwrite newer answers', async () => {
    const port = srv.info.port;
    await r.close();   // the tab the owner worked in is gone; only the forgotten one reconnects
    srv.proc.kill('SIGTERM');
    await r2.waitForSelector('#live[data-stand="fout"]', { timeout: 6000 });
    srv = await start([dir, '--port', String(port)]);
    await r2.waitForSelector('#live[data-stand="live"]', { timeout: 8000 });
    await new Promise((ok) => setTimeout(ok, 800));
    const x = snapOf(dir, REGISTER_ID);
    eq(x?.decisions[0]?.choice, 'o0', 'choice after reconnect');
    eq(x?.done, true, 'done after reconnect');
    r = await ctx.newPage(); await r.goto(url('register.html'));
    await r.waitForSelector('#live[data-stand="live"]', { timeout: 4000 });
  });

  // ---- server goes away ---------------------------------------------------
  await check('when the server stops, the page falls back and keeps working locally', async () => {
    srv.proc.kill('SIGTERM');
    await r.waitForSelector('#live[data-stand="fout"]', { timeout: 6000 });
    await r.check('article input[type=radio] >> nth=1');
    // The key is the page id.
    const stored = await r.evaluate((id) => JSON.parse(localStorage.getItem('dp:' + id)), REGISTER_ID);
    eq(stored.ID.keus, 'o1', 'localStorage');
  });
  await ctx.close();

  // ---- static mode --------------------------------------------------------
  const sc = await browser.newContext();
  const s = await sc.newPage();
  let requests = 0;
  s.on('request', (q) => { if (!q.url().startsWith('file:') && !/fonts\.|fontshare/.test(q.url())) requests++; });
  await s.goto('file://' + path.join(dir, 'option.html'));
  await check('file:// keeps the static behaviour', async () => {
    await s.waitForTimeout(300);
    eq(await s.getAttribute('#live', 'data-stand'), 'lokaal', 'state');
    eq(await s.textContent('#live'), 'Your choices stay in this browser.', 'text');
    await s.check('.choice input[type=radio] >> nth=0');
    await s.waitForTimeout(600);
    eq(requests, 0, 'network requests from a static page');
    eq(await s.textContent('#count'), '1 of 1 chosen', 'counter');
  });
  await sc.close();

  // ---- HTTPS behind tailscale serve ----------------------------------------
  if (proxyPort) {
    srv = await start([dir]);
    let host = '';
    try {
      execFileSync('tailscale', ['serve', '--bg', `--https=${proxyPort}`, `http://127.0.0.1:${srv.info.port}`], { stdio: 'ignore' });
      host = JSON.parse(execFileSync('tailscale', ['status', '--json'], { encoding: 'utf8' })).Self.DNSName.replace(/\.$/, '');
      const hc = await browser.newContext(); const h = await hc.newPage();
      const ws = []; h.on('websocket', (w) => ws.push(w.url()));
      const errs = []; h.on('console', (m) => { if (/mixed content/i.test(m.text())) errs.push(m.text()); });
      await h.goto(`https://${host}:${proxyPort}/option.html`);
      await check(`behind HTTPS (https://${host}:${proxyPort}) live mode works with no mixed content`, async () => {
        await h.waitForSelector('#live[data-stand="live"]', { timeout: 6000 });
        await h.check('.choice input[type=radio] >> nth=2');
        await until(() => snapOf(dir, OPTION_ID)?.decisions[0]?.choice === 'C: another direction', 6000);
        await run(['--read', path.join(dir, 'option.html')]);
        await h.waitForSelector('#live[data-stand="ontvangen"]', { timeout: 6000 });
        eq(ws.length, 0, 'websockets'); eq(errs.length, 0, 'mixed content errors');
      });
      if (shots) { fs.mkdirSync(shots, { recursive: true }); await h.locator('.toolbar').screenshot({ path: path.join(shots, 'https-tailscale-received.png') }); }
      await hc.close();
    } finally {
      try { execFileSync('tailscale', ['serve', `--https=${proxyPort}`, 'off'], { stdio: 'ignore' }); } catch {}
      srv.proc.kill('SIGTERM');
    }
  }

  // ---- pages without rounds export exactly as before -------------------------
  // Golden text captured from the templates on main before rounds existed; only path and date vary.
  const today = new Date().toISOString().slice(0, 10);
  const golden = {
    en: ['# Decisions: TOPIC · dp-2026-10-15-live-test\n\npage: `PATH` · answered DATE\n\n| decision | choice | remark |\n|---|---|---|\n| 1. DECISION_TITLE | B: the proposal | go ¦ with B |\n',
      '# PAGE_TITLE · dp-2026-10-15-register-test\npage: PATH · DATE\n\nID  SHORT_TITLE\n    choice: short label for the export\n    note: first line\n                 second line\n'],
    nl: ['# Decisions: TOPIC · dp-2026-10-15-live-test\n\npage: `PATH` · beantwoord DATE\n\n| beslissing | keuze | toelichting |\n|---|---|---|\n| 1. DECISION_TITLE | B: the proposal | go ¦ with B |\n',
      '# PAGE_TITLE · dp-2026-10-15-register-test\npage: PATH · DATE\n\nID  SHORT_TITLE\n    keuze: short label for the export\n    toelichting: first line\n                 second line\n'],
  };
  for (const lang of ['en', 'nl']) {
    const gd = makePages(lang);
    const gc = await browser.newContext(); const g = await gc.newPage();
    await check(`a page without rounds exports exactly as before (${lang})`, async () => {
      await g.goto('file://' + path.join(gd, 'option.html'));
      await g.check('.choice input[type=radio] >> nth=1'); await g.fill('.choice input[type=text]', 'go | with B');
      let md = null; g.once('dialog', (x) => { md = x.defaultValue(); x.dismiss(); });
      await g.click('#copy'); await until(() => md !== null);
      eq(md, golden[lang][0].replace('PATH', path.join(gd, 'option.html')).replace('DATE', today), 'option export');
      await g.goto('file://' + path.join(gd, 'register.html'));
      await g.check('article input[type=radio] >> nth=0'); await g.fill('textarea[data-notitie]', 'first line\nsecond line');
      eq(await g.evaluate(() => exportTekst()), golden[lang][1].replace('PATH', path.join(gd, 'register.html')).replace('DATE', today), 'register export');
      eq(await g.evaluate(() => document.querySelectorAll('.ronde-kop, .besloten-regel').length), 0, 'no round chrome on a page without rounds');
      eq(await g.textContent('#rondestand'), lang === 'nl' ? '1 besloten · 0 open' : '1 decided · 0 open', 'status line without rounds');
    });
    await gc.close(); fs.rmSync(gd, { recursive: true, force: true });
  }

  // ---- rounds: register page ---------------------------------------------------
  rd = makeRoundsPages('en');
  {
    const rc = await browser.newContext({ viewport: { width: 1280, height: 900 } }); const q = await rc.newPage();
    await q.goto('file://' + path.join(rd, 'register-rounds.html'));
    const A = (id) => `article[data-id="${id}"]`;
    const stand = () => q.textContent('#rondestand');
    const cls = (id) => q.evaluate((i) => [...document.querySelector(`article[data-id="${i}"]`).classList].filter((c) => ['open', 'besloten', 'ingeklapt'].includes(c)).sort().join(','), id);
    const pick = (id, n = 0) => q.check(`${A(id)} input[type=radio] >> nth=${n}`);
    const note = async (id, t) => { await q.fill(`#n-${id}`, t); await q.locator(`#n-${id}`).blur(); await q.waitForTimeout(500); };
    await check('register rounds: status line counts open and new on a fresh page', async () => {
      eq(await stand(), '0 decided · 6 open · 3 new this round', 'status');
      eq(await q.textContent(A('Aa') + ' .ronde-tag'), 'Round 2', 'round tag');
      eq(await q.textContent(A('Aa') + ' .ronde-id'), 'Aa', 'id in the header');
    });
    await check('register rounds: the note is the entry of the follow-up group, quoted once, with its meaning', async () => {
      eq(await q.textContent(A('Aa') + ' .ronde-uit'), 'from your note on A', 'header');
      eq(await q.textContent(A('Aa') + ' .ronde-noot'), 'What does it cost?', 'frozen quote');
      eq(await q.getAttribute(A('Aa') + ' .ronde-noot', 'data-label'), 'You wrote in round 1:', 'label');
      eq(await q.textContent(A('Aa') + ' .ronde-betekenis'), 'What that means: You want a price before you choose.', 'meaning');
      eq(await q.isVisible(A('Ab') + ' .ronde-schreef'), false, 'quoted once: not again above Ab');
      eq(await q.isVisible(A('Ab') + ' .ronde-tag'), true, 'Ab keeps its tag line');
      eq(await q.textContent(A('Ab') + ' .ronde-uit'), 'from your note on A', 'Ab takes the group quote');
      eq(await q.isVisible('#n-Aa'), true, 'each follow-up has its own note field');
      eq(await q.locator('article[data-id="Aa"] .notitie-regel').isVisible(), false, 'no empty note line on a follow-up without its own follow-ups');
    });
    await check('register rounds: a choice with open follow-ups stays open', async () => {
      await pick('A');
      eq(await cls('A'), 'open', 'A');
      await pick('Aa', 1);
      eq(await cls('A'), 'open', 'A with Ab still open');
      eq(await stand(), '1 decided · 5 open · 3 new this round', 'status');
    });
    await check('register rounds: the parent is decided once its follow-ups are, and folds to one line', async () => {
      await pick('Ab', 0);
      eq(await cls('Aa'), 'besloten', 'Aa');
      eq(await cls('A'), 'besloten,ingeklapt', 'A');
      eq(await stand(), '3 decided · 3 open · 3 new this round', 'status');
      eq(await q.textContent(A('A') + ' .besloten-regel span'), 'Decided in round 1: short label for the export', 'summary');
      eq(await q.isVisible(A('A') + ' .opties'), false, 'options hidden when folded');
      eq(await q.isVisible(A('Aa') + ' .besloten-regel'), false, 'no fold without data-decided');
    });
    await check('register rounds: "change" expands a folded question and it stays editable', async () => {
      await q.click(A('A') + ' .besloten-regel button');
      eq(await cls('A'), 'besloten', 'expanded');
      eq(await q.getAttribute(A('A') + ' .besloten-regel button', 'aria-expanded'), 'true', 'aria');
      await pick('A', 1);
      eq(await q.textContent(A('A') + ' .besloten-regel span'), 'Decided in round 1: short label', 'summary follows the new choice');
      eq(await cls('A'), 'besloten', 'stays open while being changed');
      await q.click(A('A') + ' .besloten-regel button');
      eq(await cls('A'), 'besloten,ingeklapt', 'folded again');
    });
    await check('register rounds: a note-only answer with an open follow-up keeps the parent open; its note becomes a link', async () => {
      await note('B', 'Which printer do we mean?');
      eq(await cls('B'), 'open', 'B with open Ba');
      eq(await q.textContent(A('Ba') + ' .ronde-noot'), 'Which printer do we mean?', 'quotes the live note');
      eq(await q.textContent(A('Ba') + ' .ronde-uit'), 'from your note on B', 'header');
      eq(await q.textContent(A('B') + ' .notitie-tekst'), 'Your note (round 1) → continued in Ba', 'one line in place of the note');
      eq(await q.getAttribute(A('B') + ' .notitie-tekst a', 'href'), '#dp-Ba', 'link to the follow-up');
      eq(await q.isVisible('#n-B'), false, 'note field hidden');
      eq(await q.evaluate(() => { const t = document.getElementById('n-B'); return [t.readOnly, t.value]; }).then(JSON.stringify), '[true,"Which printer do we mean?"]', 'kept in the DOM, read-only');
      await q.click('.filter button[data-filter="open"]');
      eq(await q.evaluate(() => document.querySelector('article[data-id="B"]').hidden), false, 'B shown under Open');
      await q.click('.filter button[data-filter="alles"]');
      await note('Ba', 'The one in the back office');
      eq(await cls('B'), '', 'note-only B, follow-up answered: answered, not decided, not open');
    });
    await check('register rounds: "change" reopens the old note for editing', async () => {
      await q.click(A('B') + ' .notitie-regel button');
      eq(await q.isVisible('#n-B'), true, 'visible');
      eq(await q.evaluate(() => document.getElementById('n-B').readOnly), false, 'editable');
      await q.fill('#n-B', 'Which printer, the one downstairs?');
      await q.waitForTimeout(500);
      eq(await q.isVisible('#n-B'), true, 'does not fold while typing');
      eq(await q.textContent(A('Ba') + ' .ronde-noot'), 'Which printer, the one downstairs?', 'the quote follows');
      await q.click(A('B') + ' .notitie-regel button');
      eq(await q.isVisible('#n-B'), false, 'folded again');
    });
    await check('register rounds: a note answered without a follow-up shows the quote and the answer, and counts as answered', async () => {
      await note('C', 'Is this in the template?');
      eq(await cls('C'), '', 'answered, not open, not new');
      eq(await q.textContent(A('C') + ' .notitie-quote'), 'Is this in the template?', 'read-only quote');
      eq(await q.textContent(A('C') + ' .agent-antwoord'), 'Answer: Yes, it is already in the template.', 'agent answer');
      eq(await q.evaluate(() => document.getElementById('n-C').readOnly), true, 'read-only');
      eq(await stand(), '3 decided · 0 open · 3 new this round', 'status');
    });
    await check('register rounds: the export names round and parent per row and notes per round', async () => {
      const ex = await q.evaluate(() => exportTekst());
      if (!ex.includes('A  Question A\n    round: 1\n    choice: short label\n')) throw new Error('A row: ' + ex);
      if (!ex.includes('Aa  Question Aa\n    round: 2 · follows from: A\n    choice: short label\n')) throw new Error('Aa row: ' + ex);
      if (!ex.includes('B  Question B\n    round: 1\n    choice: NOTE ONLY\n    note (round 1): Which printer, the one downstairs?')) throw new Error('B row (read-only note still exported): ' + ex);
      if (!ex.includes('Ba  Question Ba\n    round: 2 · follows from: B\n    choice: NOTE ONLY\n    note (round 2): The one in the back office')) throw new Error('Ba row: ' + ex);
    });
    await rc.close();
  }
  // ---- rounds: option page -------------------------------------------------------
  {
    const oc = await browser.newContext({ viewport: { width: 1280, height: 900 } }); const o = await oc.newPage();
    o.on('dialog', (x) => x.dismiss());
    await o.goto('file://' + path.join(rd, 'option-rounds.html'));
    const stand = () => o.textContent('#rondestand');
    const sec = (n) => `section.decision:has(input[name="d${n}"])`;
    const cls = (n) => o.evaluate((s) => [...document.querySelector(s).classList].filter((c) => ['open', 'besloten', 'ingeklapt'].includes(c)).sort().join(','), sec(n));
    const remark = (n, t) => o.fill(sec(n) + ' .choice input[type=text]', t);
    await check('option rounds: status, entry header, parent/child logic, fold and expand', async () => {
      eq(await stand(), '0 decided · 6 open · 3 new this round', 'fresh');
      eq(await o.textContent(sec('1a') + ' .ronde-id'), '1a', 'id shown without the d');
      eq(await o.textContent(sec('1a') + ' .ronde-uit'), 'from your note on 1', 'header');
      eq(await o.textContent(sec('1a') + ' .ronde-noot'), 'What does it cost?', 'quote');
      eq(await o.isVisible(sec('1b') + ' .ronde-schreef'), false, 'quoted once');
      eq(await o.textContent(sec('1b') + ' .ronde-uit'), 'from your note on 1', '1b takes the group quote');
      await o.check(sec('1') + ' input[type=radio] >> nth=1');
      eq(await cls('1'), 'open', 'd1 with open follow-ups');
      await o.check(sec('1a') + ' input[type=radio] >> nth=0'); await o.check(sec('1b') + ' input[type=radio] >> nth=0');
      eq(await cls('1'), 'besloten,ingeklapt', 'd1 folded');
      eq(await o.textContent(sec('1') + ' .besloten-regel span'), 'Decided in round 1: B: the proposal', 'summary');
      eq(await o.isVisible(sec('1') + ' .options'), false, 'cards hidden');
      await o.click(sec('1') + ' .besloten-regel button');
      eq(await o.isVisible(sec('1') + ' .choice'), true, 'expanded');
    });
    await check('option rounds: the filter "To answer" shows only questions without a choice or a note, on a click', async () => {
      const shown = () => o.evaluate(() => [...document.querySelectorAll('section.decision')].filter((x) => x.offsetParent !== null).map((x) => x.querySelector('input[type=radio]').name));
      const labels = () => o.evaluate(() => [...document.querySelectorAll('#filter button')].map((b) => b.textContent));
      eq((await labels()).join('|'), 'All (6)|To answer (3)|Answered (3)', 'counts');
      await o.click('#filter button[data-f="open"]');
      eq((await shown()).join(','), 'd2,d2a,d3', 'only the questions still to answer');
      eq(await o.getAttribute('#filter button[data-f="open"]', 'aria-pressed'), 'true', 'pressed');
      await o.check(sec('3') + ' input[type=radio] >> nth=0');
      eq((await shown()).join(','), 'd2,d2a,d3', 'does not vanish under the cursor');
      eq((await labels()).join('|'), 'All (6)|To answer (2)|Answered (4)', 'counts follow live');
      await o.click('#filter button[data-f="beantwoord"]');
      eq((await shown()).join(','), 'd1,d1a,d1b,d3', 'answered');
      await o.evaluate(() => { const k = Object.keys(localStorage).find((x) => x.startsWith('decision-page:')); const d = JSON.parse(localStorage[k]); delete d[document.querySelector('section.decision:has(input[name="d3"])').querySelector('.choice').dataset.decision]; localStorage[k] = JSON.stringify(d); });
      await o.reload();
      eq((await shown()).length, 6, 'a reload shows all');
    });
    await check('option rounds: the remark becomes the entry of its follow-up, and stays exported', async () => {
      await remark('2', 'Depends on the printer');
      // Typed while the follow-up already exists, the field stays open (never fold under the cursor);
      // the real flow is a remark from round 1 and a page reloaded with round 2 on it.
      eq(await o.isVisible(sec('2') + ' .choice input[type=text]'), true, 'not folded while typing');
      await o.reload();
      eq(await cls('2'), 'open', 'remark-only d2 with open d2a');
      eq(await o.textContent(sec('2a') + ' .ronde-noot'), 'Depends on the printer', 'live quote');
      eq(await o.textContent(sec('2') + ' .notitie-tekst'), 'Your note (round 1) → continued in 2a', 'one line');
      eq(await o.isVisible(sec('2') + ' .choice input[type=text]'), false, 'input hidden');
      eq(await o.evaluate((s) => document.querySelector(s + ' .choice input[type=text]').readOnly, sec('2')), true, 'read-only');
      await remark('2a', 'Back office'); await remark('3', 'Is this in the template?');
      await o.reload();
      eq(await cls('2'), '', 'answered');
      eq(await o.textContent(sec('3') + ' .agent-antwoord'), 'Answer: Yes, it is already in the template.', 'answer under the remark');
      eq(await stand(), '3 decided · 0 open · 3 new this round', 'status');
    });
    await check('option rounds: the markdown carries round and parent columns, read-only remarks included', async () => {
      let md = null; o.removeAllListeners('dialog'); o.once('dialog', (x) => { md = x.defaultValue(); x.dismiss(); });
      await o.click('#copy'); await until(() => md !== null);
      if (!md.includes('| decision | round | follows from | choice | remark |\n|---|---|---|---|---|\n')) throw new Error('header: ' + md);
      if (!md.includes('| 1a. DECISION_TITLE | 2 | d1 | A: keep as is |  |')) throw new Error('1a row: ' + md);
      if (!md.includes('| 1. DECISION_TITLE | 1 |  | B: the proposal |  |')) throw new Error('1 row: ' + md);
      if (!md.includes('| 2. DECISION_TITLE | 1 |  | not chosen yet | Depends on the printer |')) throw new Error('2 row: ' + md);
    });
    await oc.close();
  }
  // Live: round and parent travel to the answers file and --read on a page with rounds.
  await check('rounds: round and parent land in the answers file and in --read', async () => {
    const rs = await start([rd]);
    try {
      const lc = await browser.newContext(); const l = await lc.newPage();
      await l.goto(rs.info.base + 'register-rounds.html');
      await l.waitForSelector('#live[data-stand="live"]', { timeout: 4000 });
      await l.check('article[data-id="Aa"] input[type=radio] >> nth=0');
      const s = await until(() => { const x = snapOf(rd, ROUNDS_REGISTER_ID); return x?.decisions?.find((d) => d.id === 'Aa')?.choice && x; });
      const aa = s.decisions.find((d) => d.id === 'Aa'), a = s.decisions.find((d) => d.id === 'A');
      eq(aa.round, 2, 'round'); eq(aa.parent, 'A', 'parent'); eq(a.round, 1, 'parent round'); eq(a.parent, null, 'no parent');
      const md = (await run(['--read', path.join(rd, 'register-rounds.html')])).out;
      if (!md.includes('round: 2 · follows from: A')) throw new Error('--read: ' + md);
      await lc.close();
    } finally { rs.proc.kill('SIGTERM'); }
  });

  // ---- Dutch: the button, the hint and the status line -------------------------------
  {
    const nd = makePages('nl'); makeRoundsPages('nl', nd);
    const ns = await start([nd]);
    try {
      const nc = await browser.newContext(); const n = await nc.newPage();
      await check('nl: "Verwerk mijn antwoorden" with its hint on both templates', async () => {
        for (const f of ['option.html', 'register.html']) {
          await n.goto(ns.info.base + f);
          await n.waitForSelector('#done', { timeout: 4000 });
          eq(await n.textContent('#done'), 'Verwerk mijn antwoorden', f + ' label');
          eq(await n.textContent('#done-hint'), 'Ik verwerk je keuzes en notities. Nieuwe vragen komen als volgende ronde onder de vraag waar ze uit voortkwamen.', f + ' hint');
        }
      });
      await check('nl: status line, round tag and fold text', async () => {
        await n.goto(ns.info.base + 'register-rounds.html');
        await n.waitForSelector('#live[data-stand="live"]', { timeout: 4000 });
        eq(await n.textContent('#rondestand'), '0 besloten · 6 open · 3 nieuw in deze ronde', 'status');
        eq(await n.textContent('article[data-id="Aa"] .ronde-tag'), 'Ronde 2', 'tag');
        for (const id of ['A', 'Aa', 'Ab']) await n.check(`article[data-id="${id}"] input[type=radio] >> nth=0`);
        eq(await n.textContent('article[data-id="A"] .besloten-regel span'), 'Besloten in ronde 1: short label for the export', 'summary');
        eq(await n.textContent('article[data-id="A"] .besloten-regel button'), 'wijzig', 'toggle');
        eq(await n.textContent('article[data-id="Aa"] .ronde-uit'), 'uit jouw notitie bij A', 'entry header');
        eq(await n.getAttribute('article[data-id="Aa"] .ronde-noot', 'data-label'), 'Je schreef in ronde 1:', 'quote label');
        await n.fill('#n-B', 'Welke printer?'); await n.locator('#n-B').blur(); await n.waitForTimeout(500);
        eq(await n.textContent('article[data-id="B"] .notitie-tekst'), 'Jouw notitie (ronde 1) → verder in Ba', 'note line');
      });
      await nc.close();
    } finally { ns.proc.kill('SIGTERM'); fs.rmSync(nd, { recursive: true, force: true }); }
  }

  // ---- theme switch on both templates (owner's standing rule) ---------------------------
  // The stamp must be on <html> before <body> exists (no flash), from the key the switch writes.
  await check('theme: both templates have the switch, and the stamp lands before first paint after a reload', async () => {
    for (const f of ['option-rounds.html', 'register-rounds.html']) {
      const tc = await browser.newContext({ colorScheme: 'light' });
      await tc.addInitScript(() => {
        // Init scripts run before <html> exists: watch the document, not the element.
        new MutationObserver((m, ob) => { if (document.documentElement?.hasAttribute('data-theme')) { window.__stampEarly = !document.body; ob.disconnect(); } })
          .observe(document, { attributes: true, subtree: true, childList: true, attributeFilter: ['data-theme'] });
      });
      const t = await tc.newPage();
      await t.goto('file://' + path.join(rd, f));
      eq(await t.locator('button[data-thema]').count(), 3, f + ' switch');
      await t.click('button[data-thema="dark"]');
      eq(await t.getAttribute('html', 'data-theme'), 'dark', f + ' stamp');
      eq(await t.getAttribute('button[data-thema="dark"]', 'aria-pressed'), 'true', f + ' pressed');
      await t.reload();
      eq(await t.evaluate(() => window.__stampEarly), true, f + ' stamped before <body>');
      await t.click('button[data-thema="auto"]');
      eq(await t.getAttribute('html', 'data-theme'), null, f + ' auto clears the stamp');
      await tc.close();
    }
  });

  // ---- check.mjs refuses what would silently regress ---------------------------------------
  await check('check.mjs passes a template page and fails one without theme switch or done button', async () => {
    const cd = makeRoundsPages('en');
    const env = { ...process.env, PLAYWRIGHT_DIR: pwDir };
    const chk = (f) => new Promise((ok) => { execFile(process.execPath, [path.join(SKILL, 'check.mjs'), path.join(cd, f), '--out', path.join(cd, '.check')], { env }, (e, out, err) => ok({ code: e ? e.code : 0, out: out + err })); });
    try {
      for (const f of ['option-rounds.html', 'register-rounds.html']) { const r = await chk(f); eq(r.code, 0, f + ': ' + r.out.slice(-300)); }
      const html = fs.readFileSync(path.join(cd, 'option-rounds.html'), 'utf8');
      fs.writeFileSync(path.join(cd, 'no-theme.html'), html.replace(/<div class="thema"[\s\S]*?<\/div>/, '').replace(ROUNDS_OPTION_ID, 'dp-2026-11-08-no-theme'));
      let r = await chk('no-theme.html'); eq(r.code, 1, 'no theme switch'); if (!/theme switch/.test(r.out)) throw new Error(r.out);
      fs.writeFileSync(path.join(cd, 'no-done.html'), html.replace("klaarKnop.id = 'done'", "klaarKnop.id = 'finished'").replace(ROUNDS_OPTION_ID, 'dp-2026-11-08-no-done'));
      r = await chk('no-done.html'); eq(r.code, 1, 'no done button'); if (!/done button/.test(r.out)) throw new Error(r.out);
      if (fs.existsSync(path.join(cd, '.decision-page-serve.json'))) throw new Error('check.mjs left a server running');
    } finally { fs.rmSync(cd, { recursive: true, force: true }); }
  });

  // ---- screenshots ----------------------------------------------------------
  if (shots) {
    fs.mkdirSync(shots, { recursive: true });
    srv = await start([dir]);
    for (const scheme of ['light', 'dark']) for (const width of [390, 1280]) for (const mode of ['live', 'static']) {
      const c = await browser.newContext({ viewport: { width, height: 844 }, colorScheme: scheme, deviceScaleFactor: 2 });
      const pg = await c.newPage();
      for (const [file, sel, d] of [['option.html', '.toolbar', dir], ['register.html', '.balkhoes', dir], ['option-rounds.html', '.toolbar', rd], ['register-rounds.html', '.balkhoes', rd]]) {
        if (d === rd && mode === 'live') continue;
        await pg.goto(mode === 'live' ? srv.info.base + file : 'file://' + path.join(d, file));
        if (mode === 'live') await pg.waitForSelector('#live[data-stand="live"]'); else await pg.waitForTimeout(300);
        const name = `${file.replace('.html', '')}-${mode}-${scheme}-${width}`;
        await pg.locator(sel).screenshot({ path: path.join(shots, name + '.png') });
        await pg.screenshot({ path: path.join(shots, name + '-viewport.png') });
        const wide = await pg.evaluate(() => document.documentElement.scrollWidth > document.documentElement.clientWidth);
        if (wide) { fail++; console.log(`  FAIL: horizontal scroll on ${name}`); }
      }
      await c.close();
    }
    srv.proc.kill('SIGTERM');
    console.log(`  screenshots: ${shots}`);
  }
} finally {
  await browser.close();
  try { srv?.proc.kill('SIGTERM'); } catch {}
  fs.rmSync(dir, { recursive: true, force: true });
  try { fs.rmSync(rd, { recursive: true, force: true }); } catch {}
}
console.log(`live.render: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);

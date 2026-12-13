// SPDX-License-Identifier: Apache-2.0
// uat.mjs: one JSON per UAT round is the truth; the page is rendered from it, versioned,
// and both the owner (on the page, via serve.mjs) and the agent (tick) record verdicts.
// Run: node --test test/uat.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const CLI = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'uat.mjs');
const run = (...args) => spawnSync(process.execPath, [CLI, ...args], { encoding: 'utf8' });
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'uat-'));
const read = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));

function round(dir) {
  const f = path.join(dir, 'round.json');
  const r = run('new', f, '--id', 'dp-2026-10-18-release-x', '--title', 'Test round X', '--subject', 'release X · abc1234', '--lang', 'en');
  assert.equal(r.status, 0, r.stderr);
  fs.writeFileSync(f, JSON.stringify({ ...read(f), tests: [
    { id: 'T1', title: 'The dialog opens', where: 'app', account: 'editor', steps: ['Sign in.'], expected: 'The dialog opens.', source: 'dialog.ts', history: [] },
    { id: 'T2', title: 'A <b>bold</b> claim & more', where: 'site', account: 'none', steps: ['Open it.'], expected: 'It "works".', source: 'x.ts', history: [] },
  ] }, null, 1));
  return f;
}

test('new writes a round at version 1 with a log line', () => {
  const f = round(tmp());
  const j = read(f);
  assert.equal(j.id, 'dp-2026-10-18-release-x');
  assert.equal(j.version, 1);
  assert.equal(j.log.length, 1);
});

test('render writes a page next to the round, carrying the page id, the version and every test', () => {
  const f = round(tmp());
  const r = run('render', f);
  assert.equal(r.status, 0, r.stderr);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  assert.match(html, /data-page-id="dp-2026-10-18-release-x"/);
  assert.match(html, /page v1/);
  assert.match(html, /<article data-id="T1"/);
  assert.match(html, /<article data-id="T2"/);
  // Text is escaped, never injected.
  assert.ok(html.includes('A &lt;b&gt;bold&lt;/b&gt; claim &amp; more'));
  assert.ok(fs.existsSync(path.join(path.dirname(f), 'register.js')));
});

test('render puts consecutive tests with the same group under one heading', () => {
  const f = round(tmp());
  const j = read(f);
  j.tests[0].group = 'Editors'; j.tests[1].group = 'Editors';
  j.tests.push({ id: 'T3', title: 'A viewer sees it', where: 'app', account: 'viewer', group: 'Viewers', groupIntro: 'Read-only access.', steps: ['Open.'], expected: 'Seen.', source: 'y.ts', history: [] });
  fs.writeFileSync(f, JSON.stringify(j, null, 1));
  assert.equal(run('render', f).status, 0);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  assert.equal((html.match(/<div class="groep"><h2>Editors<\/h2>/g) || []).length, 1);
  assert.match(html, /<div class="groep"><h2>Viewers<\/h2><p>Read-only access.<\/p><\/div>/);
  assert.ok(html.indexOf('<h2>Editors</h2>') < html.indexOf('data-id="T1"') && html.indexOf('data-id="T2"') < html.indexOf('<h2>Viewers</h2>'));
});

test('pdf writes a paper version with a box per verdict (needs Playwright via PLAYWRIGHT_DIR)', { skip: !process.env.PLAYWRIGHT_DIR && 'PLAYWRIGHT_DIR not set' }, () => {
  const dir = tmp(); const f = round(dir);
  const out = path.join(dir, 'tablet.pdf');
  const r = run('pdf', f, '--out', out);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(fs.statSync(out).size > 1000);
  assert.ok(!fs.existsSync(out.replace(/\.pdf$/, '.print.html')), 'the intermediate page is removed');
});

test('tick records the agent verdict, bumps the version and shows it on the page', () => {
  const f = round(tmp());
  const r = run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok', '--where', 'local stack abc1234', '--note', 'dialog seen');
  assert.equal(r.status, 0, r.stderr);
  const j = read(f);
  assert.equal(j.version, 2);
  const h = j.tests[0].history.at(-1);
  assert.deepEqual([h.by, h.verdict, h.where, h.note], ['agent', 'ok', 'local stack abc1234', 'dialog seen']);
  assert.match(j.log.at(-1).text, /T1/);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  assert.match(html, /page v2/);
  assert.match(html, /local stack abc1234/);
});

test('tick refuses an unknown test, an unknown verdict and an agent tick without where', () => {
  const f = round(tmp());
  assert.notEqual(run('tick', f, 'T9', '--by', 'agent', '--verdict', 'ok', '--where', 'x').status, 0);
  assert.notEqual(run('tick', f, 'T1', '--by', 'agent', '--verdict', 'maybe', '--where', 'x').status, 0);
  assert.notEqual(run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok').status, 0);
  assert.equal(read(f).version, 1, 'a refused tick changes nothing');
});

test('sync takes the owner answers and attachments into the history once', () => {
  const dir = tmp();
  const f = round(dir);
  run('render', f);
  const id = 'dp-2026-10-18-release-x';
  fs.writeFileSync(path.join(dir, id + '.answers.json'), JSON.stringify({ pageId: id, at: '2026-10-18T10:00:00Z',
    decisions: [{ id: 'T1', question: 'The dialog opens', choice: 'o0', label: 'seen as expected', note: '' },
      { id: 'T2', question: 'x', choice: 'o1', label: 'differs', note: 'the word is wrong' }] }));
  fs.mkdirSync(path.join(dir, id + '.attachments', 'T2'), { recursive: true });
  fs.writeFileSync(path.join(dir, id + '.attachments', 'T2', '1792320657788-42e8f429.png'), 'png');
  const r = run('sync', f);
  assert.equal(r.status, 0, r.stderr);
  let j = read(f);
  assert.deepEqual(j.tests.map((t) => t.history.at(-1)?.verdict), ['ok', 'differs']);
  assert.equal(j.tests[1].history.at(-1).by, 'owner');
  assert.equal(j.tests[1].history.at(-1).note, 'the word is wrong');
  assert.deepEqual(j.tests[1].history.at(-1).attachments, [`${id}.attachments/T2/1792320657788-42e8f429.png`]);
  const v = j.version;
  run('sync', f);
  j = read(f);
  assert.equal(j.version, v, 'nothing new, no new version');
  assert.equal(j.tests[1].history.length, 1);
});

test('read prints a summary per test with the last verdict of each side', () => {
  const f = round(tmp());
  run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok', '--where', 'e2e');
  const r = run('read', f);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /T1 .*agent: ok/);
  assert.match(r.stdout, /T2 .*agent: -/);
});

// ---------- language (English by default, or agentBrain's locale, or ask) ----------
const runEnv = (env, ...args) => spawnSync(process.execPath, [CLI, ...args], { encoding: 'utf8', env: { ...process.env, ...env } });

test('new takes --lang, else AGENTBRAIN_LOCALE, else agentBrain defaultLocale, else refuses and asks', () => {
  const dir = tmp();
  const brain = path.join(dir, 'brain.json');
  fs.writeFileSync(brain, JSON.stringify({ defaultLocale: 'nl' }));
  const none = path.join(dir, 'none.json');
  const mk = (name, env, ...extra) => runEnv({ AGENTBRAIN_LOCALE: '', AGENTBRAIN_BRAIN_JSON: none, ...env }, 'new', path.join(dir, name), '--id', 'dp-2026-10-18-lang-' + name.replace('.json', ''), ...extra);
  assert.equal(mk('flag.json', {}, '--lang', 'en').status, 0);
  assert.equal(read(path.join(dir, 'flag.json')).lang, 'en');
  assert.equal(mk('env.json', { AGENTBRAIN_LOCALE: 'nl_NL' }).status, 0);
  assert.equal(read(path.join(dir, 'env.json')).lang, 'nl');
  assert.equal(mk('brain-round.json', { AGENTBRAIN_BRAIN_JSON: brain }).status, 0);
  assert.equal(read(path.join(dir, 'brain-round.json')).lang, 'nl');
  const r = mk('ask.json', {});
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /--lang/);
  assert.ok(!fs.existsSync(path.join(dir, 'ask.json')));
});

// ---------- a file for the client, without a connection to the agent ----------
test('export --audience client writes one standalone page without code paths or agent notes', () => {
  const dir = tmp();
  const f = round(dir);
  run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok', '--where', 'internal-host.example', '--note', 'internal note');
  const out = path.join(dir, 'for-client.html');
  const r = run('export', f, '--out', out, '--audience', 'client');
  assert.equal(r.status, 0, r.stderr);
  const html = fs.readFileSync(out, 'utf8');
  assert.ok(!html.includes('src="register.js"'), 'register.js is inlined');
  assert.ok(!html.includes('dialog.ts'), 'no source paths');
  assert.ok(!html.includes('internal-host.example') && !html.includes('internal note'), 'no agent notes');
  assert.match(html, /id="download-answers"/);
  assert.ok(!html.includes('source in the code') && !html.includes('reach the agent'), 'the client lede, not the owner one');
  assert.match(html, /data-page-id="dp-2026-10-18-release-x"/);
});

test('import takes a client answers file into the history, attachments included, once', () => {
  const dir = tmp();
  const f = round(dir);
  const png = 'data:image/png;base64,' + Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(16)]).toString('base64');
  const answers = path.join(dir, 'answers.json');
  fs.writeFileSync(answers, JSON.stringify({ pageId: 'dp-2026-10-18-release-x', at: '2026-10-19T09:00:00Z', answers: [
    { id: 'T1', choice: 'o1', note: 'the button says something else', attachments: [{ name: 'shot.png', dataUrl: png }] },
    { id: 'T2', choice: 'o0', note: '' }] }));
  const r = run('import', f, answers, '--by', 'client');
  assert.equal(r.status, 0, r.stderr);
  const j = read(f);
  const h = j.tests[0].history.at(-1);
  assert.deepEqual([h.by, h.verdict, h.note], ['client', 'differs', 'the button says something else']);
  assert.equal(h.attachments.length, 1);
  assert.ok(fs.existsSync(path.join(dir, h.attachments[0])));
  const v = j.version;
  run('import', f, answers, '--by', 'client');
  assert.equal(read(f).version, v, 'the same answers twice change nothing');
});

test('import refuses an answers file for another page and an attachment that lies about its type', () => {
  const dir = tmp();
  const f = round(dir);
  const other = path.join(dir, 'other.json');
  fs.writeFileSync(other, JSON.stringify({ pageId: 'dp-2026-10-18-other', answers: [] }));
  assert.notEqual(run('import', f, other).status, 0);
  const lie = path.join(dir, 'lie.json');
  fs.writeFileSync(lie, JSON.stringify({ pageId: 'dp-2026-10-18-release-x', answers: [{ id: 'T1', choice: 'o0', attachments: [{ name: 'x.png', dataUrl: 'data:image/png;base64,' + Buffer.from('<html>').toString('base64') }] }] }));
  assert.notEqual(run('import', f, lie).status, 0);
  assert.equal(read(f).version, 1);
});

test('close takes a test out of the questions but keeps what was asked and answered', () => {
  const f = round(tmp());
  assert.equal(run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok', '--where', 'ssh', '--note', 'measured <x>').status, 0);
  const r = run('close', f, 'T1', '--reason', 'Measured by the agent');
  assert.equal(r.status, 0, r.stderr);
  const j = read(f);
  assert.equal(j.tests[0].closed.reason, 'Measured by the agent');
  assert.match(j.log.at(-1).text, /T1: closed/);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  // No article: register.js counts, filters and exports articles only, so a closed test asks nothing.
  assert.doesNotMatch(html, /<article data-id="T1"/);
  assert.match(html, /<details class="dicht" data-closed="T1">/);
  assert.match(html, /Measured by the agent/);
  // The history stays readable inside it, escaped.
  assert.ok(html.includes('measured &lt;x&gt;'));
  assert.match(html, /<article data-id="T2"/);
  assert.equal(run('close', f, 'T9', '--reason', 'x').status, 1);
  assert.equal(run('close', f, 'T2').status, 1);
});

test('render shows findings, the earlier wording of a changed test and the full history', () => {
  const f = round(tmp());
  const j = read(f);
  j.findings = [{ id: 'F1', status: 'Decision needed', title: 'Node path differs', text: 'Only <b>/usr/local</b>.' }];
  j.tests[1].previous = [{ at: '2026-11-20', title: 'Old question', steps: ['Old step.'], expected: 'Old expectation.', why: 'Measured elsewhere.' }];
  j.tests[1].history = [{ by: 'owner', verdict: null, where: 'page', note: 'line one\nline two', at: '2026-11-21T04:59:06Z', attachments: [] }];
  fs.writeFileSync(f, JSON.stringify(j, null, 1));
  assert.equal(run('render', f).status, 0);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  assert.match(html, /<section class="bevindingen">/);
  assert.match(html, /F1/);
  assert.ok(html.includes('Only &lt;b&gt;/usr/local&lt;/b&gt;.'));
  assert.ok(html.indexOf('class="bevindingen"') < html.indexOf('data-id="T1"'));
  assert.match(html, /<details class="eerder">/);
  assert.match(html, /Old question/);
  assert.match(html, /Measured elsewhere\./);
  assert.match(html, /<details class="geschiedenis">/);
  assert.ok(html.includes('line one\nline two'));
});

test('a verdict given before a question changed does not count for the new wording', () => {
  const f = round(tmp());
  assert.equal(run('tick', f, 'T1', '--by', 'agent', '--verdict', 'ok', '--where', 'ssh', '--note', 'old wording').status, 0);
  const j = read(f);
  j.tests[0].previous = [{ at: '2026-11-21', until: new Date(Date.now() + 1000).toISOString(), title: 'Old', why: 'Changed.' }];
  fs.writeFileSync(f, JSON.stringify(j, null, 1));
  assert.equal(run('render', f).status, 0);
  const html = fs.readFileSync(f.replace(/\.json$/, '.html'), 'utf8');
  const art = html.slice(html.indexOf('<article data-id="T1"'), html.indexOf('<article data-id="T2"'));
  assert.match(art, /<p class="agent open">/);
  assert.match(art, /old wording/); // still in the history
});

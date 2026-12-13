// SPDX-License-Identifier: Apache-2.0
// serve.mjs over HTTP and on the command line: health, the answers round trip,
// what it refuses (bad shape, traversal, foreign hosts, oversized bodies) and
// the --read / --stop / --detach contract an agent relies on.
// Run: node --test test/serve.test.mjs
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { makePages, start, run, until, OPTION_ID, REGISTER_ID } from './fixture.mjs';

let dir, srv, port;
before(async () => { dir = makePages(); srv = await start([dir]); port = srv.info.port; });
after(() => { srv?.proc.kill('SIGTERM'); fs.rmSync(dir, { recursive: true, force: true }); });

// Raw request: fetch() would normalise /../ away before it ever left the client.
function req(method, rawPath, { body, headers = {} } = {}) {
  return new Promise((resolve, reject) => {
    const r = http.request({ host: '127.0.0.1', port, method, path: rawPath, headers, agent: false }, (res) => {
      let data = ''; res.on('data', (c) => { data += c; }); res.on('end', () => resolve({ status: res.statusCode, headers: res.headers, body: data }));
    });
    r.on('error', reject);
    if (body !== undefined) r.write(body);
    r.end();
  });
}
const post = (obj, headers = {}) => {
  const body = typeof obj === 'string' ? obj : JSON.stringify(obj);
  return req('POST', '/api/answers', { body, headers: { 'Content-Type': 'application/json', 'X-Decision-Page': '1', ...headers } });
};
const answer = (over = {}) => ({
  pageId: OPTION_ID, title: 'Decisions: TOPIC', kind: 'option', lang: 'en', at: new Date().toISOString(),
  decisions: [{ id: 'd1', question: '1. DECISION_TITLE', choice: 'B: the proposal', label: 'B: the proposal', note: 'ship it' }],
  markdown: '# Decisions: TOPIC · ' + OPTION_ID + '\n\n| decision | choice | remark |\n|---|---|---|\n| 1. DECISION_TITLE | B: the proposal | ship it |\n', ...over,
});
const base = () => path.join(dir, OPTION_ID + '.answers');

test('start line names the url, the answers file and the pid file', () => {
  assert.equal(srv.info.root, dir);
  assert.match(srv.info.base, /^http:\/\/127\.0\.0\.1:\d+\/$/);
  assert.deepEqual(srv.info.pages.map((p) => p.id).sort(), [OPTION_ID, REGISTER_ID]);
  assert.ok(srv.info.pages.find((p) => p.id === OPTION_ID).answers.endsWith(OPTION_ID + '.answers.jsonl'));
  assert.equal(JSON.parse(fs.readFileSync(srv.info.pidFile, 'utf8')).pid, srv.proc.pid);
});

test('health answers, also under a sub path, and maps page ids to files', async () => {
  for (const p of ['/api/health', '/sub/dir/api/health']) {
    const r = await req('GET', p);
    assert.equal(r.status, 200);
    const h = JSON.parse(r.body);
    assert.equal(h.ok, true);
    assert.equal(h.pages[OPTION_ID], path.join(dir, 'option.html'));
  }
});

test('static files are served, dotfiles are not', async () => {
  const r = await req('GET', '/option.html');
  assert.equal(r.status, 200);
  assert.match(r.headers['content-type'], /text\/html/);
  assert.match(r.body, new RegExp(OPTION_ID));
  assert.equal((await req('GET', '/.decision-page-serve.json')).status, 404);
});

test('path traversal never leaves the served folder', async () => {
  fs.symlinkSync('/etc', path.join(dir, 'etc-link'));
  for (const p of ['/../../../../etc/passwd', '/..%2f..%2f..%2f..%2fetc%2fpasswd', '/%2e%2e/%2e%2e/%2e%2e/etc/passwd',
    '/sub/..%2f..%2f..%2f..%2f..%2fetc/passwd', '/..%5c..%5cetc%5cpasswd', '/option.html%00.png', '/etc-link/passwd']) {
    const r = await req('GET', p);
    assert.notEqual(r.status, 200, `${p} returned 200`);
    assert.doesNotMatch(r.body, /root:/, `${p} leaked /etc/passwd`);
  }
  fs.unlinkSync(path.join(dir, 'etc-link'));
});

test('a foreign Host header is refused (DNS rebinding)', async () => {
  assert.equal((await req('GET', '/api/health', { headers: { Host: 'evil.example:80' } })).status, 403);
  assert.equal((await req('GET', '/api/health', { headers: { Host: 'box.tail1234.ts.net:8445' } })).status, 200);
});

test('POST round trip appends JSONL and rewrites the JSON snapshot', async () => {
  const a = answer();
  let r = await post(a, { 'Tailscale-User-Login': 'someone@example.com' });
  assert.equal(r.status, 200, r.body);
  r = await post(answer({ decisions: [{ ...a.decisions[0], choice: 'C: another direction', label: 'C: another direction' }] }));
  assert.equal(r.status, 200, r.body);
  const lines = fs.readFileSync(base() + '.jsonl', 'utf8').trim().split('\n').map((l) => JSON.parse(l));
  assert.equal(lines.length, 2);
  const snap = JSON.parse(fs.readFileSync(base() + '.json', 'utf8'));
  assert.deepEqual(snap, lines[1]);
  assert.equal(snap.decisions[0].choice, 'C: another direction');
  assert.equal(snap.page, path.join(dir, 'option.html'));
  // Only whitelisted fields: no request headers, no identity, no IP.
  assert.deepEqual(Object.keys(snap).sort(), ['at', 'decisions', 'done', 'kind', 'lang', 'markdown', 'page', 'pageId', 'receivedAt', 'title']);
  assert.doesNotMatch(fs.readFileSync(base() + '.jsonl', 'utf8'), /someone@example|127\.0\.0\.1/);
  const g = await req('GET', '/api/answers?page=' + OPTION_ID);
  assert.equal(JSON.parse(g.body).decisions[0].choice, 'C: another direction');
});

test('a bad shape is rejected and writes nothing', async () => {
  const before = fs.readFileSync(base() + '.jsonl', 'utf8');
  const bad = [
    'not json',
    JSON.stringify([]),
    JSON.stringify(answer({ decisions: 'B' })),
    JSON.stringify(answer({ decisions: [{ id: 'd1', question: 'q', choice: 2, label: null, note: '' }] })),
    JSON.stringify(answer({ decisions: [{ id: 'd1', question: 'q', choice: null, label: null, note: '', extra: 1 }] })),
    JSON.stringify(answer({ secret: 'x' })),
    JSON.stringify(answer({ at: 'yesterday' })),
    JSON.stringify(answer({ kind: 'other' })),
  ];
  for (const b of bad) assert.equal((await post(b)).status, 400, b.slice(0, 80));
  assert.equal(fs.readFileSync(base() + '.jsonl', 'utf8'), before);
});

test('a page id cannot steer the write outside the folder', async () => {
  for (const id of ['../../../tmp/x', 'dp-2026-10-15-../../x', 'dp-2026-10-15-a/b', '/etc/passwd']) {
    assert.equal((await post(answer({ pageId: id }))).status, 400, id);
  }
  assert.equal((await post(answer({ pageId: 'dp-2026-10-15-not-served' }))).status, 404);
  assert.equal((await req('GET', '/api/answers?page=..%2f..%2fetc')).status, 400);
  assert.ok(!fs.readdirSync(path.dirname(dir)).some((n) => n.includes('.answers.')), 'an answers file landed outside the served folder');
});

test('cross-site style requests and oversized bodies are refused', async () => {
  const body = JSON.stringify(answer());
  assert.equal((await req('POST', '/api/answers', { body, headers: { 'Content-Type': 'application/json' } })).status, 403);
  assert.equal((await req('POST', '/api/answers', { body, headers: { 'Content-Type': 'text/plain', 'X-Decision-Page': '1' } })).status, 403);
  const huge = JSON.stringify(answer({ markdown: 'x'.repeat(70 * 1024) }));
  const r = await post(huge).catch((e) => ({ status: e.code === 'ECONNRESET' || e.code === 'EPIPE' ? 413 : 0 }));
  assert.equal(r.status, 413);
});

test('SSE reports saves, agent reads and edited pages', async () => {
  const events = [];
  const es = await new Promise((resolve) => {
    const r = http.get({ host: '127.0.0.1', port, path: '/api/events', agent: false }, (res) => {
      res.setEncoding('utf8');
      res.on('data', (c) => { for (const m of c.matchAll(/event: (\w+)\ndata: (.*)\n/g)) events.push([m[1], JSON.parse(m[2])]); });
      resolve(r);
    });
  });
  await until(() => events.some(([e]) => e === 'hello'));
  await post(answer());
  await until(() => events.some(([e, d]) => e === 'saved' && d.pageId === OPTION_ID));
  const rd = await run(['--read', path.join(dir, 'option.html')]);
  assert.equal(rd.code, 0, rd.err);
  await until(() => events.some(([e, d]) => e === 'read' && d.pageId === OPTION_ID));
  fs.appendFileSync(path.join(dir, 'option.html'), '\n');
  await until(() => events.some(([e, d]) => e === 'reload' && d.file === 'option.html'));
  assert.ok(!events.some(([e, d]) => e === 'reload' && /answers/.test(d.file)), 'answers writes must not reload the page');
  es.destroy();
});

test('--read prints the export markdown, by page path, by id and by answers file', async () => {
  const a = answer();
  assert.equal((await post(a)).status, 200);
  for (const arg of [path.join(dir, 'option.html'), base() + '.json', base() + '.jsonl']) {
    const r = await run(['--read', arg]);
    assert.equal(r.code, 0, r.err);
    assert.equal(r.out, a.markdown);
  }
  const byId = await run(['--read', OPTION_ID, '--dir', dir]);
  assert.equal(byId.out, a.markdown, byId.err);
  const fromCwd = await run(['--read', OPTION_ID], { cwd: dir });
  assert.equal(fromCwd.out, a.markdown, fromCwd.err);
  const none = await run(['--read', REGISTER_ID, '--dir', dir]);
  assert.equal(none.code, 3);
});

test('--read falls back to rendering the decisions when no markdown was sent', async () => {
  const a = answer({ markdown: undefined });
  assert.equal((await post(a)).status, 200);
  const r = await run(['--read', path.join(dir, 'option.html')]);
  assert.match(r.out, /^# Decisions: TOPIC · dp-2026-10-15-live-test\n/);
  assert.match(r.out, /\| d1 1\. DECISION_TITLE \| B: the proposal \| ship it \|/);
});

test('it refuses to bind anything but loopback', async () => {
  const r = await run([dir, '--host', '0.0.0.0']);
  assert.equal(r.code, 2);
  assert.match(r.err, /loopback only/);
});

test('--detach survives its parent, a second start reuses it, --stop ends it', async () => {
  const d2 = makePages('nl');
  try {
    const a = await run([path.join(d2, 'option.html'), '--detach']);
    assert.equal(a.code, 0, a.err);
    const info = JSON.parse(a.out);
    assert.ok(info.url.endsWith('/option.html'));
    const h = await fetch(info.base + 'api/health');
    assert.equal(h.status, 200);
    const again = await run([path.join(d2, 'register.html')]);
    const re = JSON.parse(again.out);
    assert.equal(re.reused, true);
    assert.equal(re.pid, info.pid);
    assert.ok(re.url.endsWith('/register.html'));
    const s = await run(['--stop', d2]);
    assert.equal(JSON.parse(s.out).stopped, info.pid);
    assert.ok(!fs.existsSync(path.join(d2, '.decision-page-serve.json')));
    await assert.rejects(fetch(info.base + 'api/health'));
    const s2 = await run(['--stop', d2]);
    assert.equal(s2.code, 0);
  } finally { fs.rmSync(d2, { recursive: true, force: true }); }
});

// ---------- attachments (a screenshot or file per check) ----------
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 1)]);
const JPG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 2)]);
const upload = (item, body, type, headers = {}) => req('POST', `/api/attachments?page=${REGISTER_ID}&item=${encodeURIComponent(item)}`,
  { body, headers: { 'Content-Type': type, 'Content-Length': String(body.length), 'X-Decision-Page': '1', ...headers } });

test('an attachment is stored next to the page, listed, and served back', async () => {
  const r = await upload('T1', PNG, 'image/png');
  assert.equal(r.status, 200, r.body);
  const { file } = JSON.parse(r.body);
  assert.equal(file.item, 'T1');
  assert.equal(file.type, 'image/png');
  assert.match(file.url, new RegExp(`^${REGISTER_ID}\\.attachments/T1/[0-9]+-[a-f0-9]+\\.png$`));
  assert.ok(fs.existsSync(path.join(dir, file.url)));
  const list = JSON.parse((await req('GET', `/api/attachments?page=${REGISTER_ID}`)).body);
  assert.ok(list.files.some((f) => f.url === file.url && f.item === 'T1'));
  const got = await req('GET', '/' + file.url);
  assert.equal(got.status, 200);
  assert.equal(got.headers['content-type'], 'image/png');
});

test('attachments refuse an unknown type, a type that lies, a bad item, no header and a large body', async () => {
  assert.equal((await upload('T1', Buffer.from('hello'), 'text/plain')).status, 415);
  assert.equal((await upload('T1', JPG, 'image/png')).status, 415, 'JPEG bytes sent as PNG');
  assert.equal((await upload('../x', PNG, 'image/png')).status, 400);
  assert.equal((await upload('T1', PNG, 'image/png', { 'X-Decision-Page': '' })).status, 403);
  const big = await req('POST', `/api/attachments?page=${REGISTER_ID}&item=T1`,
    { headers: { 'Content-Type': 'image/png', 'Content-Length': String(11 * 1024 * 1024), 'X-Decision-Page': '1' } });
  assert.equal(big.status, 413);
  assert.equal((await req('POST', `/api/attachments?page=dp-2099-01-01-nope&item=T1`, { body: PNG, headers: { 'Content-Type': 'image/png', 'X-Decision-Page': '1' } })).status, 404);
});

test('a removed attachment is gone from the list and the folder', async () => {
  const { file } = JSON.parse((await upload('T2', JPG, 'image/jpeg')).body);
  const name = path.basename(file.url);
  const del = await req('DELETE', `/api/attachments?page=${REGISTER_ID}&item=T2&name=${name}`, { headers: { 'X-Decision-Page': '1' } });
  assert.equal(del.status, 200, del.body);
  assert.ok(!fs.existsSync(path.join(dir, file.url)));
  const list = JSON.parse((await req('GET', `/api/attachments?page=${REGISTER_ID}`)).body);
  assert.ok(!list.files.some((f) => f.url === file.url));
  assert.equal((await req('DELETE', `/api/attachments?page=${REGISTER_ID}&item=T2&name=..%2F..%2Fx.png`, { headers: { 'X-Decision-Page': '1' } })).status, 400);
});

test('--read names the attachments with their paths', async () => {
  const { file } = JSON.parse((await upload('T3', PNG, 'image/png')).body);
  await post({ ...answer(), pageId: REGISTER_ID, kind: 'register' });
  const out = await run(['--read', REGISTER_ID, '--dir', dir]);
  assert.match(out.out, /attachments/i);
  assert.ok(out.out.includes(path.join(dir, file.url)), out.out + out.err);
});

test('--read names attachments that arrived before any answer, and still exits 3', async () => {
  const id = 'dp-2026-10-18-no-answers';
  fs.writeFileSync(path.join(dir, 'no-answers.html'), `<!doctype html><html lang="en" data-page-id="${id}"><title>x</title><article data-id="A1"></article></html>`);
  await req('GET', '/api/health');
  const r = await req('POST', `/api/attachments?page=${id}&item=A1`, { body: PNG, headers: { 'Content-Type': 'image/png', 'Content-Length': String(PNG.length), 'X-Decision-Page': '1' } });
  assert.equal(r.status, 200, r.body);
  const out = await run(['--read', id, '--dir', dir]);
  assert.equal(out.code, 3);
  assert.match(out.out, /A1: .*\.png/);
});

// "I'm done" on the page instead of in the terminal: the flag is
// stored with the answers, and --wait returns on a done the agent has not read yet.
test('done is stored as a boolean, anything else is refused', async () => {
  assert.equal((await post(answer({ done: 'yes' }))).status, 400);
  assert.equal((await post(answer({ done: true }))).status, 200);
  assert.equal(JSON.parse(fs.readFileSync(base() + '.json', 'utf8')).done, true);
  assert.equal((await post(answer())).status, 200);
  assert.equal(JSON.parse(fs.readFileSync(base() + '.json', 'utf8')).done, false);
});

test('--wait returns when the owner presses done, and not again on the same done', async () => {
  const env = { ...process.env, DECISION_PAGE_WAIT_MS: '50' };
  assert.equal((await post(answer())).status, 200);
  let finished = null;
  const waiting = run(['--wait', path.join(dir, 'option.html')], { env }).then((r) => { finished = r; return r; });
  await new Promise((r) => setTimeout(r, 400));
  assert.equal(finished, null, '--wait returned before done');
  assert.equal((await post(answer({ done: true }))).status, 200);
  const r = await waiting;
  assert.equal(r.code, 0);
  assert.match(r.out, /\| 1\. DECISION_TITLE \| B: the proposal \| ship it \|/);
  // The done it printed is read now: a second --wait keeps waiting.
  let again = null;
  const second = run(['--wait', path.join(dir, 'option.html')], { env }).then((x) => { again = x; return x; });
  await new Promise((res) => setTimeout(res, 400));
  assert.equal(again, null, 'a done already read woke the agent again');
  assert.equal((await post(answer({ done: true, at: new Date(Date.now() + 1000).toISOString() }))).status, 200);
  assert.equal((await second).code, 0);
});

// Rounds: a page with rounds sends round and parent per row; an older page
// sends neither, and its answers file must keep exactly the shape it had.
test('a row without round or parent is stored without them (old pages, old answers files)', async () => {
  assert.equal((await post(answer())).status, 200);
  const snap = JSON.parse(fs.readFileSync(base() + '.json', 'utf8'));
  assert.deepEqual(Object.keys(snap.decisions[0]).sort(), ['choice', 'id', 'label', 'note', 'question']);
  const r = await run(['--read', path.join(dir, 'option.html')]);
  assert.equal(r.out, answer().markdown);
});

test('round and parent are stored when sent, and the fallback markdown shows them', async () => {
  const rows = [
    { id: 'd5', question: '5. Printer', choice: 'B', label: 'B', note: 'which printer?', round: 1, parent: null },
    { id: 'd5a', question: '5a. Which printer', choice: null, label: null, note: 'back office', round: 2, parent: 'd5' },
  ];
  assert.equal((await post(answer({ decisions: rows, markdown: undefined }))).status, 200);
  const snap = JSON.parse(fs.readFileSync(base() + '.json', 'utf8'));
  assert.equal(snap.decisions[1].round, 2);
  assert.equal(snap.decisions[1].parent, 'd5');
  assert.equal(snap.decisions[0].parent, null);
  const r = await run(['--read', path.join(dir, 'option.html')]);
  assert.match(r.out, /\| decision \| round \| follows from \| choice \| remark \|\n\|---\|---\|---\|---\|---\|/);
  assert.match(r.out, /\| d5a 5a\. Which printer \| 2 \| d5 \| not chosen yet \| back office \|/);
  assert.match(r.out, /\| d5 5\. Printer \| 1 \|  \| B \| which printer\? \|/);
});

test('a bad round or parent is refused and writes nothing', async () => {
  const before = fs.readFileSync(base() + '.jsonl', 'utf8');
  const row = answer().decisions[0];
  for (const bad of [{ round: 0 }, { round: '2' }, { round: 1.5 }, { round: 1000 }, { parent: 5 }, { parent: 'x'.repeat(61) }]) {
    assert.equal((await post(answer({ decisions: [{ ...row, ...bad }] }))).status, 400, JSON.stringify(bad));
  }
  assert.equal(fs.readFileSync(base() + '.jsonl', 'utf8'), before);
});

test('--wait still wakes on done for a page with rounds', async () => {
  const env = { ...process.env, DECISION_PAGE_WAIT_MS: '50' };
  const rows = [{ id: 'd1a', question: '1a. Q', choice: 'A', label: 'A', note: '', round: 2, parent: 'd1' }];
  assert.equal((await post(answer({ decisions: rows }))).status, 200);
  const waiting = run(['--wait', path.join(dir, 'option.html')], { env });
  await new Promise((r) => setTimeout(r, 200));
  assert.equal((await post(answer({ decisions: rows, done: true, at: new Date(Date.now() + 5000).toISOString() }))).status, 200);
  assert.equal((await waiting).code, 0);
});

// One free note per page for open points that belong to no question.
test('a page note is stored, shows in the fallback export, and has a size limit', async () => {
  const r = await post(answer({ pageNote: 'Also: check with the designer', markdown: undefined }));
  assert.equal(r.status, 200);
  const snap = JSON.parse(fs.readFileSync(base() + '.json', 'utf8'));
  assert.equal(snap.pageNote, 'Also: check with the designer');
  const out = await run(['--read', path.join(dir, 'option.html')]);
  assert.equal(out.code, 0, out.err);
  assert.match(out.out, /Also: check with the designer/);
  assert.equal((await post(answer({ pageNote: 'x'.repeat(8001) }))).status, 400);
  assert.equal((await post(answer({ pageNote: 42 }))).status, 400);
});

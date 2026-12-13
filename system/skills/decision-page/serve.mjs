#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// serve.mjs: live mode for decision pages. Serves one page or a folder of them
// on 127.0.0.1, takes the owner's choices as they click, and writes them to
// disk so the agent reads them instead of waiting for a copy-paste.
//
//   node serve.mjs <page.html|dir> [--port N] [--detach] [--allow-host NAME]
//   node serve.mjs --read <page-id|page.html|answers.json> [--dir D]
//   node serve.mjs --wait <page-id|page.html|answers.json> [--dir D]
//   node serve.mjs --stop [page.html|dir]
//
// Start prints one JSON line: {url, answers, pages, pid, pidFile, root}.
// Answers land next to the page: <page-id>.answers.jsonl (every save, appended)
// and <page-id>.answers.json (the latest snapshot). --read prints that snapshot
// as the markdown the page's copy button produces, and drops a read marker so
// the page can say "received by the agent". --wait blocks until the owner presses
// "Process my answers" on the page (an answer with done:true the agent has not read yet),
// then prints like --read: run it as a background task and the click wakes the agent.
//
// No dependencies, on purpose: a decision page is opened from wherever the
// project lives, and an npm install there is a cost nobody should pay for this.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const SELF = fileURLToPath(import.meta.url);
const PID_NAME = '.decision-page-serve.json';
const LOG_NAME = '.decision-page-serve.log';
const PAGE_ID = /^dp-\d{4}-\d{2}-\d{2}-[a-z0-9-]+$/;
const MAX_BODY = 64 * 1024;
// Loopback only. The server is reached from elsewhere solely through a proxy
// that itself listens on the tailnet (tailscale serve), never by binding wider.
const LOOPBACK = new Set(['127.0.0.1', '::1', 'localhost']);
const MIME = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.png': 'image/png', '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg', '.gif': 'image/gif', '.pdf': 'application/pdf', '.svg': 'image/svg+xml', '.webp': 'image/webp', '.txt': 'text/plain; charset=utf-8',
  '.md': 'text/plain; charset=utf-8', '.woff2': 'font/woff2' };

// ---------- arguments ----------
function parseArgs(argv) {
  const o = { allowHost: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const val = () => { const v = argv[++i]; if (v === undefined) die(`missing value for ${a}`); return v; };
    if (a === '--port') o.port = Number(val());
    else if (a === '--host') o.host = val();
    else if (a === '--allow-host') o.allowHost.push(val().toLowerCase());
    else if (a === '--detach') o.detach = true;
    else if (a === '--read') o.read = val();
    else if (a === '--wait') o.wait = val();
    else if (a === '--dir') o.dir = val();
    else if (a === '--stop') { o.stop = true; if (argv[i + 1] && !argv[i + 1].startsWith('--')) o.target = argv[++i]; }
    else if (a === '-h' || a === '--help') { process.stdout.write(fs.readFileSync(SELF, 'utf8').split('\n').slice(2, 16).map((l) => l.replace(/^\/\/ ?/, '')).join('\n') + '\n'); process.exit(0); }
    else if (a.startsWith('--')) die(`unknown option ${a}`);
    else o.target = a;
  }
  return o;
}
function die(msg, code = 2) { process.stderr.write(`serve.mjs: ${msg}\n`); process.exit(code); }

// ---------- shared helpers ----------
function rootOf(target) {
  const abs = path.resolve(target || '.');
  if (!fs.existsSync(abs)) die(`no such file or folder: ${abs}`);
  return fs.statSync(abs).isDirectory() ? { root: fs.realpathSync(abs), entry: null } : { root: fs.realpathSync(path.dirname(abs)), entry: path.basename(abs) };
}
const alive = (pid) => { try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; } };
function readPid(root) { try { return JSON.parse(fs.readFileSync(path.join(root, PID_NAME), 'utf8')); } catch { return null; } }
const pageIdOf = (file) => {
  try { const head = fs.readFileSync(file, 'utf8').slice(0, 4096); return (head.match(/data-page-id="([^"]+)"/) || [])[1] || null; } catch { return null; }
};
// Pages under the root, by id. Shallow on purpose: a folder of decision pages,
// not a project tree. node_modules and dot-folders are never scanned.
function scanPages(root, depth = 2, out = new Map()) {
  let ents = [];
  try { ents = fs.readdirSync(root, { withFileTypes: true }); } catch { return out; }
  for (const e of ents) {
    if (e.name.startsWith('.') || e.name === 'node_modules') continue;
    const p = path.join(root, e.name);
    if (e.isDirectory() && depth > 0) scanPages(p, depth - 1, out);
    else if (e.isFile() && e.name.endsWith('.html')) {
      const id = pageIdOf(p);
      if (id && PAGE_ID.test(id) && !out.has(id)) out.set(id, p);
    }
  }
  return out;
}
const answersBase = (file, id) => path.join(path.dirname(file), id + '.answers');

// ---------- attachments ----------
// A screenshot or file per decision or check, so either side can tick it off once the test is
// validated. Stored next to the
// page as <page-id>.attachments/<item>/<time>-<random>.<ext>, served back as a static file.
// Only pictures and PDF, and only when the bytes say so: the declared type alone would let a
// renamed HTML file through, and this folder is served from the same origin as the page.
const MAX_ATTACHMENT = 10 * 1024 * 1024;
const ATTACHMENT_ITEM = /^[A-Za-z0-9_-]{1,40}$/;
const ATTACHMENT_NAME = /^[0-9]+-[a-f0-9]{8}\.(png|jpg|webp|gif|pdf)$/;
const ATTACHMENT_TYPES = {
  'image/png': { ext: '.png', ok: (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) },
  'image/jpeg': { ext: '.jpg', ok: (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff },
  'image/webp': { ext: '.webp', ok: (b) => b.subarray(0, 4).toString('latin1') === 'RIFF' && b.subarray(8, 12).toString('latin1') === 'WEBP' },
  'image/gif': { ext: '.gif', ok: (b) => b.subarray(0, 4).toString('latin1') === 'GIF8' },
  'application/pdf': { ext: '.pdf', ok: (b) => b.subarray(0, 5).toString('latin1') === '%PDF-' },
};
const TYPE_OF_EXT = Object.fromEntries(Object.entries(ATTACHMENT_TYPES).map(([t, v]) => [v.ext, t]));
const attachmentsDir = (file, id) => path.join(path.dirname(file), id + '.attachments');
/** Every attachment of a page, oldest first: item, name, absolute file, type, size, time. */
function listAttachments(file, id) { return listAttachmentsIn(attachmentsDir(file, id)); }
function listAttachmentsIn(dir) {
  const out = [];
  let items = [];
  try { items = fs.readdirSync(dir).filter((n) => ATTACHMENT_ITEM.test(n)); } catch { return out; }
  for (const item of items) {
    let names = [];
    try { names = fs.readdirSync(path.join(dir, item)).filter((n) => ATTACHMENT_NAME.test(n)); } catch { continue; }
    for (const name of names) {
      const abs = path.join(dir, item, name);
      try {
        const st = fs.statSync(abs);
        out.push({ item, name, abs, type: TYPE_OF_EXT[path.extname(name)], size: st.size, at: new Date(Number(name.split('-')[0])).toISOString() });
      } catch {}
    }
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

// ---------- validation ----------
// Strict whitelist. Whatever else a client sends (and whatever headers a proxy
// adds, such as tailscale's user-login) never reaches the answers file.
const str = (v, max, nullable = false) => (nullable && v === null) || (typeof v === 'string' && v.length <= max);
function validate(b) {
  if (!b || typeof b !== 'object' || Array.isArray(b)) return 'body must be a JSON object';
  const allowed = new Set(['pageId', 'decisions', 'at', 'title', 'kind', 'lang', 'markdown', 'done', 'pageNote']);
  for (const k of Object.keys(b)) if (!allowed.has(k)) return `unknown field: ${k}`;
  if (typeof b.pageId !== 'string' || !PAGE_ID.test(b.pageId)) return 'pageId must look like dp-YYYY-MM-DD-slug';
  if (!str(b.at, 40) || Number.isNaN(Date.parse(b.at))) return 'at must be an ISO timestamp';
  if (b.title !== undefined && !str(b.title, 300)) return 'title must be a string (max 300)';
  if (b.kind !== undefined && !['option', 'register'].includes(b.kind)) return 'kind must be option or register';
  if (b.lang !== undefined && !str(b.lang, 12)) return 'lang must be a short string';
  if (b.markdown !== undefined && !str(b.markdown, 48 * 1024)) return 'markdown must be a string (max 48 KB)';
  if (b.done !== undefined && typeof b.done !== 'boolean') return 'done must be a boolean';
  // The page note: open points that belong to no question. Optional.
  if (b.pageNote !== undefined && !str(b.pageNote, 8000)) return 'pageNote must be a string (max 8000)';
  if (!Array.isArray(b.decisions) || b.decisions.length > 200) return 'decisions must be an array (max 200)';
  // round and parent: optional, sent only by a page with rounds, so an
  // older page and an older answers file keep exactly the shape they had.
  const dkeys = new Set(['id', 'question', 'choice', 'label', 'note', 'round', 'parent']);
  for (const [i, d] of b.decisions.entries()) {
    if (!d || typeof d !== 'object' || Array.isArray(d)) return `decisions[${i}] must be an object`;
    for (const k of Object.keys(d)) if (!dkeys.has(k)) return `decisions[${i}]: unknown field ${k}`;
    if (!str(d.id, 60)) return `decisions[${i}].id must be a string (max 60)`;
    if (!str(d.question, 500)) return `decisions[${i}].question must be a string (max 500)`;
    if (!str(d.choice, 300, true)) return `decisions[${i}].choice must be a string or null`;
    if (!str(d.label, 300, true)) return `decisions[${i}].label must be a string or null`;
    if (!str(d.note, 8000)) return `decisions[${i}].note must be a string (max 8000)`;
    if (d.round !== undefined && !(Number.isInteger(d.round) && d.round >= 1 && d.round <= 999)) return `decisions[${i}].round must be an integer from 1`;
    if (d.parent !== undefined && !str(d.parent, 60, true)) return `decisions[${i}].parent must be a string (max 60) or null`;
  }
  return null;
}

// The page sends its own export text, so --read prints exactly what the copy
// button would. This fallback only covers a client that did not send it.
function toMarkdown(s) {
  if (typeof s.markdown === 'string' && s.markdown) return s.markdown.endsWith('\n') ? s.markdown : s.markdown + '\n';
  const nl = s.lang === 'nl';
  const rounds = s.decisions.some((d) => d.round !== undefined);
  const lines = [`# ${s.title || s.pageId} · ${s.pageId}`, '', `page: \`${s.page || ''}\` · ${nl ? 'beantwoord' : 'answered'} ${String(s.at).slice(0, 10)}`, '',
    rounds ? `| ${nl ? 'beslissing' : 'decision'} | ${nl ? 'ronde' : 'round'} | ${nl ? 'volgt uit' : 'follows from'} | ${nl ? 'keuze' : 'choice'} | ${nl ? 'toelichting' : 'remark'} |`
      : `| ${nl ? 'beslissing' : 'decision'} | ${nl ? 'keuze' : 'choice'} | ${nl ? 'toelichting' : 'remark'} |`, rounds ? '|---|---|---|---|---|' : '|---|---|---|'];
  for (const d of s.decisions) lines.push(`| ${d.id} ${d.question} | ${rounds ? `${d.round ?? 1} | ${d.parent || ''} | ` : ''}${d.label || d.choice || (nl ? 'nog niet gekozen' : 'not chosen yet')} | ${(d.note || '').replace(/\|/g, '¦').replace(/\n/g, ' ')} |`);
  if (s.pageNote && s.pageNote.trim()) lines.push('', `## ${nl ? 'Overige punten' : 'Other open points'}`, '', s.pageNote.trim());
  return lines.join('\n') + '\n';
}

// ---------- --read ----------
function findAnswers(arg, dir) {
  const abs = path.resolve(arg);
  if (fs.existsSync(abs) && fs.statSync(abs).isFile()) {
    if (abs.endsWith('.answers.json')) return abs;
    if (abs.endsWith('.answers.jsonl')) return abs.slice(0, -1);
    const id = pageIdOf(abs);
    if (!id) die(`no data-page-id in ${abs}`);
    return answersBase(abs, id) + '.json';
  }
  if (!PAGE_ID.test(arg)) die(`not a file and not a page id: ${arg}`);
  // A page id: look under --dir (default: here), a few levels deep.
  const want = arg + '.answers.json';
  const walk = (d, depth) => {
    let ents = [];
    try { ents = fs.readdirSync(d, { withFileTypes: true }); } catch { return null; }
    for (const e of ents) if (e.isFile() && e.name === want) return path.join(d, e.name);
    // Attachments without answers yet still name where the answers will be.
    for (const e of ents) if (e.isDirectory() && e.name === arg + '.attachments') return path.join(d, want);
    if (depth === 0) return null;
    for (const e of ents) {
      if (!e.isDirectory() || e.name === 'node_modules' || e.name === '.git') continue;
      const hit = walk(path.join(d, e.name), depth - 1);
      if (hit) return hit;
    }
    return null;
  };
  return walk(path.resolve(dir || '.'), 4) || die(`no ${want} under ${path.resolve(dir || '.')} (pass the page path or --dir)`, 3);
}
function cmdRead(o) {
  const file = findAnswers(o.read, o.dir);
  const id = path.basename(file).replace(/\.answers\.json$/, '');
  const files = listAttachmentsIn(path.join(path.dirname(file), id + '.attachments'));
  const attachments = (nl) => files.length ? `\n## ${nl ? 'Bijlagen (attachments)' : 'Attachments'}\n\n` +
    files.map((f) => `- ${f.item}: ${f.abs} (${f.type}, ${Math.ceil(f.size / 1024)} KB, ${f.at})`).join('\n') + '\n' : '';
  // Attachments can arrive before any choice: show them, and still say there are no answers.
  if (!fs.existsSync(file)) { process.stdout.write(attachments(false)); die(`no answers yet: ${file}`, 3); }
  const snap = JSON.parse(fs.readFileSync(file, 'utf8'));
  process.stdout.write(toMarkdown(snap));
  process.stdout.write(attachments(snap.lang === 'nl'));
  // The read marker is what lets the page say "received by the agent": true
  // only once an agent actually read the answers, not when the server got them.
  try { fs.writeFileSync(file.replace(/\.json$/, '.read'), JSON.stringify({ pageId: snap.pageId, at: new Date().toISOString(), snapshotAt: snap.at }) + '\n'); } catch {}
}

// ---------- --wait ----------
// The owner says "Process my answers" on the page instead of in the terminal. Waits for a snapshot with
// done:true that no --read has taken yet (an earlier round's "done" does not count again), then
// prints exactly what --read prints and drops the same read marker.
async function cmdWait(o) {
  const file = findAnswers(o.wait, o.dir);
  const unreadDone = () => {
    try {
      const snap = JSON.parse(fs.readFileSync(file, 'utf8'));
      if (snap.done !== true) return false;
      const read = JSON.parse(fs.readFileSync(file.replace(/\.json$/, '.read'), 'utf8'));
      return read.snapshotAt !== snap.at;
    } catch (e) { return e.code === 'ENOENT' && fs.existsSync(file) && JSON.parse(fs.readFileSync(file, 'utf8')).done === true; }
  };
  while (!unreadDone()) await new Promise((r) => setTimeout(r, Number(process.env.DECISION_PAGE_WAIT_MS) || 2000));
  cmdRead({ read: file });
}

// ---------- --stop ----------
async function cmdStop(o) {
  const { root } = rootOf(o.target);
  const info = readPid(root);
  if (!info) { process.stderr.write(`serve.mjs: no server running for ${root}\n`); process.stdout.write(JSON.stringify({ stopped: null, root }) + '\n'); return; }
  if (alive(info.pid)) {
    try { process.kill(info.pid, 'SIGTERM'); } catch {}
    for (let i = 0; i < 30 && alive(info.pid); i++) await new Promise((r) => setTimeout(r, 100));
  }
  try { fs.unlinkSync(path.join(root, PID_NAME)); } catch {}
  process.stdout.write(JSON.stringify({ stopped: info.pid, root }) + '\n');
}

// ---------- start ----------
function urlsFor(info, root, entry) {
  const pages = [...scanPages(root)].map(([id, f]) => ({ id, url: info.base + path.relative(root, f).split(path.sep).map(encodeURIComponent).join('/'), answers: answersBase(f, id) + '.jsonl' }));
  const want = entry ? pages.find((p) => p.url.endsWith('/' + encodeURIComponent(entry))) : pages.length === 1 ? pages[0] : null;
  return { url: want ? want.url : info.base, answers: want ? want.answers : null, pages };
}

async function cmdDetach(o, argv) {
  const { root } = rootOf(o.target);
  const existing = readPid(root);
  if (existing && alive(existing.pid)) return cmdServe(o);   // prints the reuse line
  try { fs.unlinkSync(path.join(root, PID_NAME)); } catch {}
  const log = fs.openSync(path.join(root, LOG_NAME), 'a');
  // detached: its own session, so closing the agent's shell does not take it down.
  const child = spawn(process.execPath, [SELF, ...argv.filter((a) => a !== '--detach')], { detached: true, stdio: ['ignore', log, log] });
  child.unref();
  for (let i = 0; i < 50; i++) {
    await new Promise((r) => setTimeout(r, 100));
    const info = readPid(root);
    if (info && info.pid === child.pid) { process.stdout.write(JSON.stringify(info) + '\n'); return; }
    if (child.exitCode !== null) break;
  }
  die(`server did not start, see ${path.join(root, LOG_NAME)}`, 1);
}

function cmdServe(o) {
  const { root, entry } = rootOf(o.target);
  const host = o.host || '127.0.0.1';
  if (!LOOPBACK.has(host)) die(`refusing to bind ${host}: live mode binds loopback only (use tailscale serve to reach it from your tailnet)`);
  const existing = readPid(root);
  if (existing && alive(existing.pid)) {
    const u = urlsFor(existing, root, entry);
    process.stdout.write(JSON.stringify({ ...existing, ...u, reused: true }) + '\n');
    return;
  }

  let pages = scanPages(root);
  const pageFile = (id) => pages.get(id) || (pages = scanPages(root)).get(id);
  const clients = new Set();
  const send = (event, data) => { for (const c of clients) c.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`); };

  // DNS rebinding guard: a hostile site that resolves its own name to
  // 127.0.0.1 is same-origin to the browser, so check the Host header.
  // tailscale serve keeps the *.ts.net name there.
  const hostOk = (h) => {
    const name = String(h || '').toLowerCase().replace(/:\d+$/, '').replace(/^\[|\]$/g, '');
    return LOOPBACK.has(name) || name.endsWith('.ts.net') || o.allowHost.includes(name);
  };
  const reply = (res, code, body, type = 'application/json; charset=utf-8') => {
    if (res.headersSent) return;
    res.writeHead(code, { 'Content-Type': type, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', ...(code === 413 ? { Connection: 'close' } : {}) });
    res.end(typeof body === 'string' ? body : JSON.stringify(body));
  };

  const server = http.createServer((req, res) => {
    if (!hostOk(req.headers.host)) return reply(res, 403, { error: 'host not allowed' });
    let u;
    try { u = new URL(req.url, 'http://x'); } catch { return reply(res, 400, { error: 'bad url' }); }
    // Relative URLs from a page in a subfolder arrive as /sub/api/...; match the tail.
    const api = (u.pathname.match(/(?:^|\/)api\/(health|answers|events|attachments)$/) || [])[1];

    if (api === 'health' && req.method === 'GET') { pages = scanPages(root); return reply(res, 200, { ok: true, pages: Object.fromEntries(pages) }); }

    if (api === 'events' && req.method === 'GET') {
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store', Connection: 'keep-alive', 'X-Accel-Buffering': 'no' });
      res.write('retry: 2000\nevent: hello\ndata: {}\n\n');
      clients.add(res);
      req.on('close', () => clients.delete(res));
      return;
    }

    if (api === 'answers' && req.method === 'GET') {
      const id = u.searchParams.get('page') || '';
      if (!PAGE_ID.test(id)) return reply(res, 400, { error: 'page must look like dp-YYYY-MM-DD-slug' });
      const f = pageFile(id);
      if (!f) return reply(res, 404, { error: 'unknown page id' });
      try { return reply(res, 200, fs.readFileSync(answersBase(f, id) + '.json', 'utf8')); } catch { return reply(res, 404, { error: 'no answers yet' }); }
    }

    if (api === 'answers' && req.method === 'POST') {
      // A custom header plus a JSON content type: a cross-site form or fetch cannot
      // send either without a CORS preflight, and this server answers none.
      if (req.headers['x-decision-page'] !== '1' || !/^application\/json\b/.test(req.headers['content-type'] || '')) return reply(res, 403, { error: 'missing X-Decision-Page header or JSON content type' });
      // Too large: answer 413 and close the connection once the answer is out,
      // without reading the rest of the body into memory.
      const tooLarge = () => { res.on('finish', () => req.destroy()); reply(res, 413, { error: 'body too large' }); };
      if (Number(req.headers['content-length'] || 0) > MAX_BODY) return tooLarge();
      const chunks = []; let size = 0, over = false;
      req.on('data', (c) => { if (over) return; size += c.length; if (size > MAX_BODY) { over = true; chunks.length = 0; tooLarge(); } else chunks.push(c); });
      req.on('end', () => {
        if (over) return;
        let b;
        try { b = JSON.parse(Buffer.concat(chunks).toString('utf8')); } catch { return reply(res, 400, { error: 'invalid JSON' }); }
        const err = validate(b);
        if (err) return reply(res, 400, { error: err });
        const f = pageFile(b.pageId);
        if (!f) return reply(res, 404, { error: 'unknown page id: no served page carries it' });
        const rec = { pageId: b.pageId, page: f, title: b.title ?? null, kind: b.kind ?? null, lang: b.lang ?? null, at: b.at,
          receivedAt: new Date().toISOString(),
          decisions: b.decisions.map((d) => ({ id: d.id, question: d.question, choice: d.choice ?? null, label: d.label ?? null, note: d.note ?? '',
            ...(d.round !== undefined ? { round: d.round } : {}), ...(d.parent !== undefined ? { parent: d.parent } : {}) })),
          markdown: b.markdown ?? null, done: b.done === true, ...(b.pageNote !== undefined ? { pageNote: b.pageNote } : {}) };
        const base = answersBase(f, b.pageId);
        try {
          fs.appendFileSync(base + '.jsonl', JSON.stringify(rec) + '\n');
          fs.writeFileSync(base + '.json.tmp', JSON.stringify(rec, null, 1) + '\n');
          fs.renameSync(base + '.json.tmp', base + '.json');
        } catch (e) { return reply(res, 500, { error: 'could not write answers: ' + e.code }); }
        send('saved', { pageId: b.pageId, at: rec.receivedAt });
        return reply(res, 200, { ok: true, receivedAt: rec.receivedAt });
      });
      return;
    }
    if (api === 'attachments') {
      const id = u.searchParams.get('page') || '';
      if (!PAGE_ID.test(id)) return reply(res, 400, { error: 'page must look like dp-YYYY-MM-DD-slug' });
      const f = pageFile(id);
      if (!f) return reply(res, 404, { error: 'unknown page id' });
      const pub = (a) => ({ item: a.item, name: a.name, type: a.type, size: a.size, at: a.at, url: path.relative(root, a.abs).split(path.sep).join('/') });
      if (req.method === 'GET') return reply(res, 200, { files: listAttachments(f, id).map(pub) });
      // Same gate as the answers: a custom header a cross-site request cannot send unasked.
      if (req.headers['x-decision-page'] !== '1') return reply(res, 403, { error: 'missing X-Decision-Page header' });
      const item = u.searchParams.get('item') || '';
      if (!ATTACHMENT_ITEM.test(item)) return reply(res, 400, { error: 'item must be letters, digits, - or _ (max 40)' });
      if (req.method === 'DELETE') {
        const name = u.searchParams.get('name') || '';
        if (!ATTACHMENT_NAME.test(name)) return reply(res, 400, { error: 'bad attachment name' });
        try { fs.unlinkSync(path.join(attachmentsDir(f, id), item, name)); } catch { return reply(res, 404, { error: 'no such attachment' }); }
        send('attachments', { pageId: id });
        return reply(res, 200, { ok: true });
      }
      if (req.method !== 'POST') return reply(res, 405, { error: 'method not allowed' });
      const type = String(req.headers['content-type'] || '').split(';')[0].trim().toLowerCase();
      const kind = ATTACHMENT_TYPES[type];
      if (!kind) return reply(res, 415, { error: 'only PNG, JPEG, WebP, GIF or PDF' });
      const tooLarge = () => { res.on('finish', () => req.destroy()); reply(res, 413, { error: 'attachment too large (max 10 MB)' }); };
      if (Number(req.headers['content-length'] || 0) > MAX_ATTACHMENT) return tooLarge();
      const chunks = []; let size = 0, over = false;
      req.on('data', (c) => { if (over) return; size += c.length; if (size > MAX_ATTACHMENT) { over = true; chunks.length = 0; tooLarge(); } else chunks.push(c); });
      req.on('end', () => {
        if (over) return;
        const body = Buffer.concat(chunks);
        if (!body.length || !kind.ok(body)) return reply(res, 415, { error: `the file is not a ${type}` });
        const name = `${Date.now()}-${crypto.randomBytes(4).toString('hex')}${kind.ext}`;
        const dir = path.join(attachmentsDir(f, id), item);
        try { fs.mkdirSync(dir, { recursive: true }); fs.writeFileSync(path.join(dir, name), body, { flag: 'wx' }); }
        catch (e) { return reply(res, 500, { error: 'could not store the attachment: ' + e.code }); }
        const a = listAttachments(f, id).find((x) => x.item === item && x.name === name);
        send('attachments', { pageId: id });
        return reply(res, 200, { ok: true, file: pub(a) });
      });
      return;
    }
    if (api) return reply(res, 405, { error: 'method not allowed' });
    if (req.method !== 'GET' && req.method !== 'HEAD') return reply(res, 405, { error: 'method not allowed' });

    // Static files. Decode, resolve, and refuse anything that lands outside the
    // root, including through a symlink. Dotfiles (the pid file, .check/) stay private.
    let rel;
    try { rel = decodeURIComponent(u.pathname); } catch { return reply(res, 400, { error: 'bad path' }); }
    if (rel.includes('\0') || rel.split(/[\\/]/).some((s) => s.startsWith('.') && s !== '')) return reply(res, 404, { error: 'not found' });
    let file = path.resolve(root, '.' + rel);
    if (file !== root && !file.startsWith(root + path.sep)) return reply(res, 403, { error: 'outside the served folder' });
    try {
      if (fs.statSync(file).isDirectory()) {
        if (!u.pathname.endsWith('/')) { res.writeHead(302, { Location: u.pathname.split('/').pop() + '/' }); return res.end(); }
        if (file === root && entry) { res.writeHead(302, { Location: encodeURIComponent(entry) }); return res.end(); }
        const idx = path.join(file, 'index.html');
        if (fs.existsSync(idx)) file = idx;
        else {
          const list = fs.readdirSync(file).filter((n) => n.endsWith('.html') && !n.startsWith('.'));
          return reply(res, 200, `<!doctype html><meta charset="utf-8"><title>Decision pages</title><ul>${list.map((n) => `<li><a href="${encodeURIComponent(n)}">${n.replace(/[<>&"]/g, '')}</a></li>`).join('')}</ul>`, MIME['.html']);
        }
      }
      const real = fs.realpathSync(file);
      if (real !== root && !real.startsWith(root + path.sep)) return reply(res, 403, { error: 'outside the served folder' });
      res.writeHead(200, { 'Content-Type': MIME[path.extname(real).toLowerCase()] || 'application/octet-stream', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
      if (req.method === 'HEAD') return res.end();
      fs.createReadStream(real).pipe(res);
    } catch { reply(res, 404, { error: 'not found' }); }
  });

  // Watch the folder: a page or asset edited on disk reloads open pages, and a
  // read marker from --read tells the page the agent has its answers.
  const timers = new Map();
  try {
    fs.watch(root, { recursive: true }, (_ev, name) => {
      if (!name) return;
      const n = String(name);
      clearTimeout(timers.get(n));
      timers.set(n, setTimeout(() => {
        timers.delete(n);
        if (n.endsWith('.answers.read')) {
          try { const m = JSON.parse(fs.readFileSync(path.join(root, n), 'utf8')); send('read', { pageId: m.pageId, at: m.at }); } catch {}
          return;
        }
        if (/\.answers\.json(l|\.tmp)?$/.test(n) || n.split(path.sep).some((s) => s.startsWith('.') || s === 'node_modules' || s.endsWith('.attachments'))) return;
        if (!fs.existsSync(path.join(root, n))) return;
        if (n.endsWith('.html')) pages = scanPages(root);
        send('reload', { file: n.split(path.sep).join('/') });
      }, 150));
    });
  } catch (e) { process.stderr.write(`serve.mjs: file watching unavailable (${e.code}); pages will not auto-reload\n`); }

  const ping = setInterval(() => { for (const c of clients) c.write(': ping\n\n'); }, 20000);
  const pidFile = path.join(root, PID_NAME);
  const shutdown = () => {
    clearInterval(ping);
    try { if (readPid(root)?.pid === process.pid) fs.unlinkSync(pidFile); } catch {}
    for (const c of clients) c.end();
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 500).unref();
  };
  process.on('SIGTERM', shutdown); process.on('SIGINT', shutdown); process.on('SIGHUP', () => {});

  server.on('error', (e) => die(e.code === 'EADDRINUSE' ? `port ${o.port} is in use; omit --port to pick a free one` : e.message, 1));
  server.listen(Number.isInteger(o.port) && o.port > 0 ? o.port : 0, host, () => {
    const port = server.address().port;
    const info = { pid: process.pid, port, base: `http://${host.includes(':') ? `[${host}]` : host}:${port}/`, root, pidFile };
    const out = { ...info, ...urlsFor(info, root, entry) };
    fs.writeFileSync(pidFile, JSON.stringify(out) + '\n');
    process.stdout.write(JSON.stringify(out) + '\n');
  });
}

// ---------- main ----------
const argv = process.argv.slice(2);
const opts = parseArgs(argv);
if (opts.read) cmdRead(opts);
else if (opts.wait) await cmdWait(opts);
else if (opts.stop) await cmdStop(opts);
else if (opts.detach) await cmdDetach(opts, argv);
else cmdServe(opts);

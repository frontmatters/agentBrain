// SPDX-License-Identifier: Apache-2.0
// build.mjs and read.mjs from the command line: the standalone page, --embed, refusals, and the
// answers file read back and applied to a copy of the checklist.
// Run: node --test system/skills/review-list/test/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { parseChecklist, exportJson, exportMarkdown, verdictList } from '../lib/checklist.mjs';

const SKILL = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const NL = path.join(SKILL, 'test/fixtures/checklist-nl.md');
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'review-list-'));
const run = (script, args, env = {}) => spawnSync(process.execPath, [path.join(SKILL, script), ...args], { encoding: 'utf8', env: { ...process.env, AGENTBRAIN_LOCALE: '', ...env } });

test('build: one self-contained page, page id, config, items, CSP by hash, no external reference', () => {
  const dir = tmp();
  const out = path.join(dir, 'page.html');
  const r = run('build.mjs', [NL, '--out', out, '--lang', 'nl', '--id', 'rl-2026-11-19-bakkerij', '--send-to', 'info@example.org']);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /^rl-2026-11-19-bakkerij: 9 items \(3 ask for a note\)$/m);
  const html = fs.readFileSync(out, 'utf8');
  assert.match(html, /<html lang="nl" data-page-id="rl-2026-11-19-bakkerij">/);
  assert.equal((html.match(/<li class="rl-item" data-rl-item="[0-9a-f]{8}(?:-\d+)?"/g) || []).length, 9);
  assert.equal((html.match(/data-ask-note="1"/g) || []).length, 3);
  assert.match(html, /<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'sha256-[^']+' 'sha256-[^']+'; style-src 'sha256-[^']+'; img-src data:;/);
  assert.doesNotMatch(html, /<(?:script|link|img)[^>]+(?:src|href)=/i, 'no external script, stylesheet or image');
  assert.doesNotMatch(html, /\bon[a-z]+=["']/i, 'no inline event handlers');
  assert.doesNotMatch(html, /\beval\(|new Function\(/, 'no eval');
  assert.equal((html.match(/data-theme-choice="(auto|light|dark)"/g) || []).length, 3);
  const config = JSON.parse(html.match(/<script type="application\/json" data-rl-config>(.*?)<\/script>/s)[1]);
  assert.equal(config.pageId, 'rl-2026-11-19-bakkerij');
  assert.equal(config.file, 'page.html');
  assert.equal(config.sendTo, 'info@example.org');
  assert.deepEqual(config.verdicts.map((v) => v.label), ['Klopt', 'Klopt niet', 'Weet ik niet']);
  assert.equal(config.doc.groups.flatMap((g) => g.items).length, 9);
});

test('build: --embed writes fragment, js and css; the fragment has no inline script that runs', () => {
  const dir = tmp();
  const r = run('build.mjs', [NL, '--out', path.join(dir, 'claims.html'), '--lang', 'nl', '--id', 'rl-2026-11-19-bakkerij', '--embed']);
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(fs.readdirSync(dir).sort(), ['claims.css', 'claims.fragment.html', 'claims.js']);
  const frag = fs.readFileSync(path.join(dir, 'claims.fragment.html'), 'utf8');
  assert.match(frag, /<section class="rl" data-rl data-page-id="rl-2026-11-19-bakkerij" lang="nl">/);
  assert.equal((frag.match(/<script/g) || []).length, 1);
  assert.match(frag, /<script type="application\/json" data-rl-config>/);
  const js = fs.readFileSync(path.join(dir, 'claims.js'), 'utf8');
  assert.doesNotMatch(js, /^\s*(import|export) /m, 'a classic script, not a module');
  assert.equal(spawnSync(process.execPath, ['--check', path.join(dir, 'claims.js')]).status, 0, 'the bundle parses');
  assert.match(fs.readFileSync(path.join(dir, 'claims.css'), 'utf8'), /--rl-accent/);
  assert.equal(config(frag).file, null);
});
const config = (html) => JSON.parse(html.match(/data-rl-config>(.*?)<\/script>/s)[1]);

test('build: English defaults, custom verdicts, a custom ask-note pattern, a sentence instead of an address', () => {
  const dir = tmp();
  const out = path.join(dir, 'en.html');
  const r = run('build.mjs', [path.join(SKILL, 'test/fixtures/checklist-en.md'), '--out', out, '--lang', 'en', '--verdicts', 'Right, Wrong', '--ask-note', 'phone', '--send-to', 'Reply to the email this came with.']);
  assert.equal(r.status, 0, r.stderr);
  const html = fs.readFileSync(out, 'utf8');
  const c = config(html);
  assert.match(c.pageId, /^rl-\d{4}-\d{2}-\d{2}-checklist-en$/, 'a default id from the date and the file name');
  assert.deepEqual(c.verdicts, [{ key: 'yes', label: 'Right' }, { key: 'no', label: 'Wrong' }]);
  assert.equal((html.match(/data-ask-note="1"/g) || []).length, 1);
  assert.equal(c.sendTo, 'Reply to the email this came with.');
});

test('build: refuses without a language, with a bad id, with one verdict, and with no items', () => {
  const dir = tmp();
  const out = path.join(dir, 'x.html');
  assert.match(run('build.mjs', [NL, '--out', out]).stderr, /--lang nl or --lang en/);
  assert.equal(run('build.mjs', [NL, '--out', out], { AGENTBRAIN_LOCALE: 'nl_NL' }).status, 0, 'AGENTBRAIN_LOCALE answers the language question');
  assert.match(run('build.mjs', [NL, '--out', out, '--lang', 'nl', '--id', 'dp-2026-11-19-x']).stderr, /rl-YYYY-MM-DD-slug/);
  assert.match(run('build.mjs', [NL, '--out', out, '--lang', 'nl', '--verdicts', 'Ja']).stderr, /two or three/);
  assert.match(run('build.mjs', [NL, '--out', out, '--lang', 'fr']).stderr, /no texts for that language/);
  const empty = path.join(dir, 'empty.md');
  fs.writeFileSync(empty, '# Leeg\n\nGeen items.\n');
  assert.match(run('build.mjs', [empty, '--out', out, '--lang', 'nl']).stderr, /no "- \[ \] " items/);
});

function answersFile(dir) {
  const doc = parseChecklist(fs.readFileSync(NL, 'utf8'));
  const [a, b, c] = doc.groups.flatMap((g) => g.items.map((i) => i.id));
  const state = { [a]: { verdict: 'yes', note: '', at: '2026-11-19T10:00:00.000Z' }, [b]: { verdict: 'no', note: 'Het is 010 - 765 43 21.', at: '2026-11-19T10:01:00.000Z' }, [c]: { verdict: 'unsure', note: '', at: '2026-11-19T10:02:00.000Z' } };
  const meta = { pageId: 'rl-2026-11-19-bakkerij', title: doc.title, lang: 'nl', file: 'page.html', at: '2026-11-19T10:05:00.000Z', verdicts: verdictList('Klopt,Klopt niet,Weet ik niet') };
  const file = path.join(dir, 'rl-2026-11-19-bakkerij.answers-2026-11-19.json');
  fs.writeFileSync(file, JSON.stringify(exportJson(state, doc, meta), null, 2));
  return { file, md: exportMarkdown(state, doc, meta) };
}

test('read: prints exactly the markdown the page exports', () => {
  const dir = tmp();
  const { file, md } = answersFile(dir);
  const r = run('read.mjs', [file]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.stdout, md);
  assert.match(r.stdout, /^Pagina: rl-2026-11-19-bakkerij \(page\.html\)$/m);
});

test('read --apply: writes <name>.answered.md with markers and the note, never the checklist itself', () => {
  const dir = tmp();
  const { file } = answersFile(dir);
  const src = path.join(dir, 'checklist.md');
  fs.copyFileSync(NL, src);
  const before = fs.readFileSync(src, 'utf8');
  const r = run('read.mjs', [file, '--apply', src]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stderr, /3 answer\(s\) written to .*checklist\.answered\.md/);
  assert.equal(fs.readFileSync(src, 'utf8'), before, 'the source is untouched');
  const out = fs.readFileSync(path.join(dir, 'checklist.answered.md'), 'utf8');
  assert.match(out, /^- \[x\] Adres: /m);
  assert.match(out, /^- \[!\] Telefoonnummer .*\n {2}> Toelichting: Het is 010 - 765 43 21\.$/m);
  assert.match(out, /^- \[\?\] Geopend /m);
  assert.equal((out.match(/^- \[ \] /gm) || []).length, 6);
  assert.match(run('read.mjs', [file, '--apply', src, '--out', src]).stderr, /never overwritten/);
});

test('read: refuses a file that is not a review-list answers file', () => {
  const dir = tmp();
  const f = path.join(dir, 'x.json');
  fs.writeFileSync(f, JSON.stringify({ pageId: 'dp-2026-11-19-x', answers: [] }));
  const r = run('read.mjs', [f]);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /not a review-list answers file/);
});

test('build and read run when called through a symlinked skill directory', () => {
  const dir = tmp();
  const link = path.join(dir, 'skill-link');
  fs.symlinkSync(SKILL, link);
  const out = path.join(dir, 'page.html');
  const b = spawnSync(process.execPath, [path.join(link, 'build.mjs'), NL, '--out', out, '--lang', 'nl', '--id', 'rl-2026-11-19-link'], { encoding: 'utf8' });
  assert.equal(b.status, 0, b.stderr);
  assert.match(b.stdout, /^rl-2026-11-19-link: 9 items/m, 'build.mjs printed nothing: the entry check missed the symlink');
  assert.ok(fs.existsSync(out));
  const r = spawnSync(process.execPath, [path.join(link, 'read.mjs')], { encoding: 'utf8' });
  assert.match(r.stderr, /usage: read\.mjs/, 'read.mjs did nothing: the entry check missed the symlink');
});

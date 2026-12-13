// SPDX-License-Identifier: Apache-2.0
// test-rm-template.mjs: run with `node --test`. Checks the PDF structure rm-template.mjs
// writes (xref offsets, page count, page size) without a PDF library.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildPdf, title, TEMPLATES, SIZES } from './rm-template.mjs';

const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'rm-template.mjs');

// Every xref entry must point at the "N 0 obj" it names, or readers repair or refuse the file.
function checkXref(buf) {
  const s = buf.toString('latin1');
  const start = Number(s.match(/startxref\n(\d+)\n%%EOF\n$/)[1]);
  assert.equal(s.slice(start, start + 4), 'xref');
  const [, count] = s.slice(start).match(/^xref\n0 (\d+)\n/);
  const rows = s.slice(start).split('\n').slice(3, 2 + Number(count));
  rows.forEach((row, i) => {
    const off = Number(row.slice(0, 10));
    assert.equal(s.slice(off, off + `${i + 1} 0 obj`.length), `${i + 1} 0 obj`, `xref row ${i + 1}`);
  });
  return s;
}

test('every template at every size is a well-formed PDF with the asked page count', () => {
  for (const name of Object.keys(TEMPLATES)) {
    for (const size of Object.keys(SIZES)) {
      const s = checkXref(buildPdf(name, { size, pages: 3, lang: 'nl' }));
      assert.match(s, /^%PDF-1\.4\n/);
      assert.match(s, /\/Count 3 >>/);
      assert.equal(s.match(/\/Type \/Page /g).length, 3);
      const [w, h] = SIZES[size].map((mm) => (mm * 72 / 25.4).toFixed(2));
      assert.ok(s.includes(`/MediaBox [0 0 ${w} ${h}]`), `${name} ${size} MediaBox`);
    }
  }
});

test('stream lengths match their content', () => {
  const s = buildPdf('meeting', { lang: 'en' }).toString('latin1');
  for (const m of s.matchAll(/<< \/Length (\d+) >>\nstream\n/g)) {
    const from = m.index + m[0].length;
    assert.equal(s.slice(from + Number(m[1]), from + Number(m[1]) + 10), '\nendstream');
  }
});

test('labels follow the language; a plain ruling carries none', () => {
  assert.match(buildPdf('meeting', { lang: 'nl' }).toString('latin1'), /\(Actiepunten\) Tj/);
  assert.match(buildPdf('meeting', { lang: 'en' }).toString('latin1'), /\(Action items\) Tj/);
  assert.doesNotMatch(buildPdf('grid', { lang: 'nl' }).toString('latin1'), / Tj /, 'a grid carries no text');
});

test('titles name the ruling and a size other than the Paper Pro', () => {
  assert.equal(title('grid', { lang: 'nl' }), 'Ruitjes 5 mm');
  assert.equal(title('lined', { lang: 'en', spacing: 8.5 }), 'Lined 8,5 mm');
  assert.equal(title('day', { lang: 'nl', size: 'rm2' }), 'Dagplanner (rM2)');
  assert.equal(title('meeting', { lang: 'en', size: 'a4' }), 'Meeting (A4)');
});

test('bad input is refused with a reason', () => {
  assert.throws(() => buildPdf('nope'), /unknown template/);
  assert.throws(() => buildPdf('grid', { size: 'a3' }), /unknown size/);
  assert.throws(() => buildPdf('grid', { pages: 0 }), /pages/);
  assert.throws(() => buildPdf('grid', { spacing: 1 }), /spacing/);
  assert.throws(() => buildPdf('grid', { lang: 'fr' }), /unknown language/);
});

test('the CLI writes one file per template and refuses without a language', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'rmt-'));
  try {
    const env = { ...process.env, AGENTBRAIN_LOCALE: '', AGENTBRAIN_BRAIN_JSON: path.join(dir, 'none.json') };
    const out = execFileSync('node', [SCRIPT, 'make', 'all', '--lang=en', '--pages=2', `--out=${dir}`], { env, encoding: 'utf8' });
    assert.equal(out.trim().split('\n').length, Object.keys(TEMPLATES).length);
    assert.ok(fs.existsSync(path.join(dir, 'Grid 5 mm.pdf')));
    assert.throws(() => execFileSync('node', [SCRIPT, 'make', 'grid', `--out=${dir}`], { env, stdio: 'pipe' }), /no language set/);
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
});

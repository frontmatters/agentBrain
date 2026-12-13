// SPDX-License-Identifier: Apache-2.0
// Builds a throwaway folder of decision pages from the real templates, so the
// tests exercise what an agent would copy, not a hand-made stand-in.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const SKILL = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const SERVE = path.join(SKILL, 'serve.mjs');
export const OPTION_ID = 'dp-2026-10-15-live-test';
export const REGISTER_ID = 'dp-2026-10-15-register-test';

export function makePages(lang = 'en') {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dp-live-')));
  const opt = fs.readFileSync(path.join(SKILL, 'template.html'), 'utf8')
    .replaceAll('dp-YYYY-MM-DD-SLUG', OPTION_ID).replace('<html lang="en"', `<html lang="${lang}"`);
  fs.writeFileSync(path.join(dir, 'option.html'), opt);
  const reg = fs.readFileSync(path.join(SKILL, 'template-register.html'), 'utf8')
    .replaceAll('dp-YYYY-MM-DD-SLUG', REGISTER_ID).replace('lang="LANG"', `lang="${lang}"`).replaceAll('STORE_KEY', 'register-test');
  fs.writeFileSync(path.join(dir, 'register.html'), reg);
  fs.writeFileSync(path.join(dir, 'register.js'), fs.readFileSync(path.join(SKILL, 'register.js'), 'utf8').replaceAll('STORE_KEY', 'register-test'));
  return dir;
}

// Start serve.mjs and resolve with its JSON start line.
export function start(args) {
  return new Promise((resolve, reject) => {
    const p = spawn(process.execPath, [SERVE, ...args], { stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '', err = '';
    p.stdout.on('data', (c) => { out += c; const nl = out.indexOf('\n'); if (nl >= 0) resolve({ proc: p, info: JSON.parse(out.slice(0, nl)) }); });
    p.stderr.on('data', (c) => { err += c; });
    p.on('exit', (code) => reject(new Error(`serve.mjs exited ${code}: ${err}`)));
  });
}

export function run(args, opts = {}) {
  return new Promise((resolve) => {
    const p = spawn(process.execPath, [SERVE, ...args], { stdio: ['ignore', 'pipe', 'pipe'], ...opts });
    let out = '', err = '';
    p.stdout.on('data', (c) => { out += c; }); p.stderr.on('data', (c) => { err += c; });
    p.on('exit', (code) => resolve({ code, out, err }));
  });
}

export const until = async (fn, ms = 4000) => {
  const end = Date.now() + ms;
  for (;;) { const v = await fn(); if (v) return v; if (Date.now() > end) throw new Error('timed out waiting'); await new Promise((r) => setTimeout(r, 50)); }
};

// Pages with rounds, built from the same templates. Register: A (decided
// in round 1, folds) with follow-ups Aa (round 2, a frozen quote and a meaning line) and Ab; B with
// follow-up Ba (no frozen quote: it quotes B's live note); C, whose note the agent answered without
// a follow-up (data-answer). Option: the same shape as d1, d1a, d1b, d2, d2a, d3.
export const ROUNDS_OPTION_ID = 'dp-2026-11-08-rounds-option';
export const ROUNDS_REGISTER_ID = 'dp-2026-11-08-rounds-register';
export function makeRoundsPages(lang = 'en', dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'dp-rounds-')))) {
  const reg = fs.readFileSync(path.join(SKILL, 'template-register.html'), 'utf8');
  const art = reg.match(/<article data-id="ID"[\s\S]*?<\/article>/)[0];
  const make = (id, attrs) => art.replaceAll('ID', id).replace(`data-id="${id}"`, `data-id="${id}" ${attrs}`).replaceAll('SHORT_TITLE', 'Question ' + id);
  const arts = [make('A', 'data-decided="1"'), make('Aa', 'data-round="2" data-parent="A" data-quote="What does it cost?" data-meaning="You want a price before you choose."'),
    make('Ab', 'data-round="2" data-parent="A"'), make('B', ''), make('Ba', 'data-round="2" data-parent="B"'), make('C', 'data-answer="Yes, it is already in the template."')].join('\n');
  fs.writeFileSync(path.join(dir, 'register-rounds.html'), reg.replace(art, arts)
    .replaceAll('dp-YYYY-MM-DD-SLUG', ROUNDS_REGISTER_ID).replace('lang="LANG"', `lang="${lang}"`).replaceAll('STORE_KEY', 'rounds-test'));
  fs.writeFileSync(path.join(dir, 'register.js'), fs.readFileSync(path.join(SKILL, 'register.js'), 'utf8').replaceAll('STORE_KEY', 'rounds-test'));
  const opt = fs.readFileSync(path.join(SKILL, 'template.html'), 'utf8');
  const sec = opt.match(/<section class="decision">[\s\S]*?<\/section>/)[0];
  const msec = (n, attrs) => sec.replace('<section class="decision">', `<section class="decision" ${attrs}>`)
    .replaceAll('1. DECISION_TITLE', `${n}. DECISION_TITLE`).replaceAll('name="d1"', `name="d${n}"`);
  const secs = [msec('1', 'data-decided="1"'), msec('1a', 'data-round="2" data-parent="d1" data-quote="What does it cost?" data-meaning="You want a price before you choose."'),
    msec('1b', 'data-round="2" data-parent="d1"'), msec('2', ''), msec('2a', 'data-round="2" data-parent="d2"'), msec('3', 'data-answer="Yes, it is already in the template."')].join('\n');
  fs.writeFileSync(path.join(dir, 'option-rounds.html'), opt.replace(sec, secs)
    .replaceAll('dp-YYYY-MM-DD-SLUG', ROUNDS_OPTION_ID).replace('<html lang="en"', `<html lang="${lang}"`));
  return dir;
}

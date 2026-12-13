#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// read.mjs: take a counterpart's answers in from the file they mailed back.
//
//   node read.mjs <answers.json>                         print the markdown the page exported
//   node read.mjs <answers.json> --apply <checklist.md> [--out <file.md>]
//        write a copy of the checklist with [x] (first verdict), [!] (second), [?] (third) and the
//        note as indented quote lines; default <name>.answered.md next to the checklist. Never the
//        checklist itself: the markdown is the single source and stays as the author wrote it.
//
// Ids that the checklist no longer has (an item edited after the page was built) are listed on
// stderr; their answers are not lost, they are in the printed markdown.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { exportMarkdown, fromJson, applyAnswers } from './lib/checklist.mjs';
import { textFor } from './lib/text.mjs';

const die = (msg, code = 1) => { process.stderr.write(`read.mjs: ${msg}\n`); process.exit(code); };
const PAGE_ID = /^rl-\d{4}-\d{2}-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*$/;

function main(argv) {
  const pos = [];
  const opt = {};
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--apply' || argv[i] === '--out') { if (argv[i + 1] === undefined) die(`${argv[i]} needs a value`, 2); opt[argv[i].slice(2)] = argv[i += 1]; } else if (argv[i].startsWith('--')) die(`unknown option ${argv[i]}`, 2);
    else pos.push(argv[i]);
  }
  if (!pos[0]) die('usage: read.mjs <answers.json> [--apply <checklist.md> [--out <file.md>]]', 2);
  let parsed;
  try { parsed = fromJson(JSON.parse(fs.readFileSync(pos[0], 'utf8'))); } catch (e) { die(`${pos[0]}: ${e.message}`); }
  const { doc, state, meta } = parsed;
  if (!PAGE_ID.test(meta.pageId || '')) die(`${pos[0]}: no valid page id (got "${meta.pageId}")`);
  process.stdout.write(exportMarkdown(state, doc, meta));
  if (!opt.apply) return;
  const src = path.resolve(opt.apply);
  const out = path.resolve(opt.out || src.replace(/(\.md)?$/i, '.answered.md'));
  if (out === src) die('--out is the checklist itself; the source is never overwritten, pick another file');
  const r = applyAnswers(fs.readFileSync(src, 'utf8'), state, { noteLabel: textFor(meta.lang).exportNote });
  fs.writeFileSync(out, r.markdown);
  process.stderr.write(`read.mjs: ${r.applied} answer(s) written to ${out}\n`);
  if (r.unmatched.length) process.stderr.write(`read.mjs: ${r.unmatched.length} answer(s) for items the checklist no longer has (edited since the page was built): ${r.unmatched.join(', ')}\n`);
}

// Skills are installed as symlinks, so argv[1] is often a link while import.meta.url is
// already resolved: compare real paths, or the CLI stays silent.
const invokedPath = (() => { try { return process.argv[1] && fs.realpathSync(process.argv[1]); } catch { return null; } })();
if (invokedPath === fileURLToPath(import.meta.url)) main(process.argv.slice(2));

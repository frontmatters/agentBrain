#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// build.mjs: a markdown checklist in, a review page out. The markdown stays the single source:
// rebuild after every edit, never edit the page.
//
//   node build.mjs <checklist.md> --out <page.html> [--id rl-YYYY-MM-DD-slug] [--title "..."]
//        [--lang nl|en] [--verdicts "Klopt,Klopt niet,Weet ik niet"] [--send-to <address or sentence>]
//        [--ask-note <regex>] [--embed]
//
// Default: one self-contained HTML file. CSS and script inline, a Content-Security-Policy that
// allows only those two (by hash) and nothing else, so the page makes no request at all and works
// from file://. --embed writes <name>.fragment.html, <name>.js and <name>.css for a site's own
// layout instead: no inline script, so it runs under script-src 'self'.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { parseChecklist, inlineHtml, escapeHtml, verdictList } from './lib/checklist.mjs';
import { textFor, TEXT } from './lib/text.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));
export const PAGE_ID = /^rl-\d{4}-\d{2}-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*$/;

const die = (msg, code = 1) => { process.stderr.write(`build.mjs: ${msg}\n`); process.exit(code); };
const slug = (s) => String(s).toLowerCase().normalize('NFKD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '') || 'list';

/** The browser script: lib/text.mjs, lib/export.mjs and review.js as one classic script (an IIFE). */
export function bundle() {
  const strip = (src) => src
    .replace(/^\/\/ SPDX-License-Identifier:.*\n/m, '')
    .replace(/^import [^;]+;\n/gm, '')
    .replace(/^export (?=(?:const|function|async function|let|class) )/gm, '');
  const read = (f) => strip(fs.readFileSync(path.join(HERE, f), 'utf8'));
  return `// SPDX-License-Identifier: Apache-2.0\n// review-list (bundled by build.mjs from lib/text.mjs, lib/export.mjs and review.js; edit those)\n(() => {\n'use strict';\n${read('lib/text.mjs')}\n${read('lib/export.mjs')}\n${read('review.js')}\n})();\n`;
}

const blocksHtml = (blocks) => blocks.map((b) => (b.type === 'ul'
  ? `<ul class="rl-plain">${b.items.map((t) => `<li>${inlineHtml(t)}</li>`).join('')}</ul>`
  : `<p>${inlineHtml(b.text)}</p>`)).join('\n');

/** The list itself, the same in both modes. */
export function fragmentHtml(doc, config) {
  const groups = doc.groups.map((g) => {
    const h = g.heading ? `<h${g.level}>${inlineHtml(g.heading)}</h${g.level}>\n` : '';
    const intro = g.intro.length ? `${blocksHtml(g.intro)}\n` : '';
    const items = g.items.length
      ? `<ul class="rl-items">\n${g.items.map((it) => `<li class="rl-item" data-rl-item="${it.id}"${it.askNote ? ' data-ask-note="1"' : ''}><div class="rl-item__text">${inlineHtml(it.text)}</div></li>`).join('\n')}\n</ul>\n`
      : '';
    return h + intro + items;
  }).join('');
  // The config is data, not script: type="application/json" never runs, so CSP does not count it.
  const json = JSON.stringify(config).replace(/</g, '\\u003c');
  return `<section class="rl" data-rl data-page-id="${config.pageId}" lang="${config.lang}">
<header class="rl-head">
<h1>${inlineHtml(config.title)}</h1>
<p class="rl-id">${config.pageId}</p>
${doc.intro.length ? `<div class="rl-intro">\n${blocksHtml(doc.intro)}\n</div>\n` : ''}</header>
<div class="rl-list">
${groups}</div>
<script type="application/json" data-rl-config>${json}</script>
</section>`;
}

const ICONS = {
  auto: '<path d="M2 3h12v8H2z"/><path d="M6 14h4"/><path d="M8 11v3"/>',
  light: '<circle cx="8" cy="8" r="3.2"/><path d="M8 1v1.6M8 13.4V15M15 8h-1.6M2.6 8H1M12.9 3.1l-1.1 1.1M4.2 11.8l-1.1 1.1M12.9 12.9l-1.1-1.1M4.2 4.2L3.1 3.1"/>',
  dark: '<path d="M13.4 9.6A5.8 5.8 0 0 1 6.4 2.6a5.9 5.9 0 1 0 7 7z"/>',
};

function themeSwitch(T) {
  const label = { auto: T.system, light: T.light, dark: T.dark };
  return `<div class="rl-theme" role="group" aria-label="${escapeHtml(T.view)}">
${Object.keys(ICONS).map((k) => `<button type="button" data-theme-choice="${k}" aria-pressed="false" title="${escapeHtml(label[k])}" aria-label="${escapeHtml(label[k])}"><svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[k]}</svg></button>`).join('\n')}
</div>`;
}

const sha = (s) => `'sha256-${crypto.createHash('sha256').update(s, 'utf8').digest('base64')}'`;

/** One self-contained file: inline style and script, allowed by hash and nothing else. */
export function standaloneHtml(doc, config) {
  const T = textFor(config.lang);
  const css = fs.readFileSync(path.join(HERE, 'review.css'), 'utf8');
  const js = bundle();
  // Before the first paint, so a dark choice does not flash light. Same key as review.js.
  const stamp = `try{var t=localStorage.getItem(${JSON.stringify(`rl:${config.pageId}-theme`)});if(t==="light"||t==="dark")document.documentElement.setAttribute("data-theme",t);}catch(e){}`;
  for (const [name, s] of [['script', js], ['style', css]]) if (s.toLowerCase().includes(`</${name}`)) throw new Error(`inline ${name} contains </${name}`);
  const csp = `default-src 'none'; script-src ${sha(stamp)} ${sha(js)}; style-src ${sha(css)}; img-src data:; base-uri 'none'; form-action 'none'`;
  return `<!doctype html>
<html lang="${config.lang}" data-page-id="${config.pageId}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="${csp}">
<meta name="referrer" content="no-referrer">
<title>${escapeHtml(config.title)}</title>
<script>${stamp}</script>
<style>${css}</style>
</head>
<body class="rl rl--page">
<main class="rl-shell">
${themeSwitch(T)}
${fragmentHtml(doc, config)}
</main>
<script>${js}</script>
</body>
</html>
`;
}

function parseArgs(argv) {
  const opt = { pos: [] };
  for (let i = 0; i < argv.length; i += 1) {
    const a = argv[i];
    if (a === '--embed') opt.embed = true;
    else if (a.startsWith('--')) {
      const k = a.slice(2);
      if (!['out', 'id', 'title', 'lang', 'verdicts', 'send-to', 'ask-note'].includes(k)) die(`unknown option ${a}`, 2);
      if (argv[i + 1] === undefined) die(`${a} needs a value`, 2);
      opt[k] = argv[i += 1];
    } else opt.pos.push(a);
  }
  return opt;
}

export function build(argv) {
  const opt = parseArgs(argv);
  const src = opt.pos[0];
  if (!src || !opt.out) die('usage: build.mjs <checklist.md> --out <page.html> [--id rl-YYYY-MM-DD-slug] [--title] [--lang nl|en] [--verdicts "A,B,C"] [--send-to <address or sentence>] [--ask-note <regex>] [--embed]', 2);
  // The page speaks the counterpart's language; never guess it (same rule as uat).
  const lang = opt.lang || (process.env.AGENTBRAIN_LOCALE || '').slice(0, 2).toLowerCase();
  if (!lang) die('which language does the counterpart read? pass --lang nl or --lang en');
  if (!TEXT[lang]) die(`--lang ${lang}: no texts for that language (have: ${Object.keys(TEXT).join(', ')}); add them in lib/text.mjs`);
  const md = fs.readFileSync(src, 'utf8');
  let pattern;
  if (opt['ask-note']) { try { pattern = new RegExp(opt['ask-note'], 'i'); } catch (e) { die(`--ask-note: ${e.message}`); } }
  const doc = parseChecklist(md, { askNotePattern: pattern });
  const total = doc.groups.reduce((n, g) => n + g.items.length, 0);
  if (!total) die(`${src}: no "- [ ] " items found`);
  const pageId = opt.id || `rl-${new Date().toISOString().slice(0, 10)}-${slug(path.basename(src, path.extname(src)))}`;
  if (!PAGE_ID.test(pageId)) die(`--id ${pageId}: a page id looks like rl-YYYY-MM-DD-slug`);
  let verdicts;
  try { verdicts = verdictList(opt.verdicts || textFor(lang).verdicts); } catch (e) { die(e.message); }
  const out = path.resolve(opt.out);
  const base = opt.embed ? out.replace(/\.html?$/i, '') : out;
  const config = {
    pageId, title: opt.title || doc.title || path.basename(src), lang,
    file: opt.embed ? null : path.basename(out), verdicts, sendTo: opt['send-to'] || '',
    doc: { title: doc.title, groups: doc.groups.map((g) => ({ heading: g.heading, level: g.level, items: g.items.map(({ id, text }) => ({ id, text })) })) },
  };
  fs.mkdirSync(path.dirname(out), { recursive: true });
  const written = [];
  if (opt.embed) {
    const name = path.basename(base);
    const files = {
      [`${base}.fragment.html`]: `<!-- review-list ${pageId}: include ${name}.css in <head> and ${name}.js (defer) once on the page. Built from ${path.basename(src)}; rebuild, do not edit. -->\n${fragmentHtml(doc, config)}\n`,
      [`${base}.js`]: bundle(),
      [`${base}.css`]: fs.readFileSync(path.join(HERE, 'review.css'), 'utf8'),
    };
    for (const [f, s] of Object.entries(files)) { fs.writeFileSync(f, s); written.push(f); }
  } else {
    fs.writeFileSync(out, standaloneHtml(doc, config));
    written.push(out);
  }
  return { pageId, items: total, askNote: doc.groups.reduce((n, g) => n + g.items.filter((i) => i.askNote).length, 0), written };
}

// Skills are installed as symlinks, so argv[1] is often a link while import.meta.url is
// already resolved: compare real paths, or the CLI stays silent.
const invokedPath = (() => { try { return process.argv[1] && fs.realpathSync(process.argv[1]); } catch { return null; } })();
if (invokedPath === fileURLToPath(import.meta.url)) {
  const r = build(process.argv.slice(2));
  process.stdout.write(`${r.pageId}: ${r.items} items (${r.askNote} ask for a note)\n${r.written.join('\n')}\n`);
}

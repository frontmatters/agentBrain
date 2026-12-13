#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// rm-template.mjs: writable page templates for the reMarkable as plain PDFs.
//
// Why PDFs and not "real" templates: a native template lives in the tablet's system folder,
// needs SSH (developer mode on the Paper Pro) and is wiped by every firmware update. A PDF
// goes through the cloud like any document, survives updates, syncs to every device, and you
// write on it the same way. Duplicate it on the tablet for each new use.
//
// The PDF is written directly (vector lines, the PDF base font Helvetica): no Chrome, no
// fonts to install, no dependencies, so it runs the same on macOS, Linux and Windows.
//
// Usage:
//   rm-template.mjs list
//   rm-template.mjs make <name>|all [--size pro|rm2|a4] [--pages N] [--spacing MM]
//                                   [--lang nl|en] [--out DIR]
// Prints the path of every PDF it wrote. The file name is the title the tablet shows.
// Language: --lang, then $AGENTBRAIN_LOCALE, then defaultLocale in agentBrain's brain.json;
// nothing set: refuse (the same order as the uat skill), so the agent asks.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));

// Page sizes in mm. pro: reMarkable Paper Pro screen; rm2: reMarkable 2 screen; both 3:4. a4 for a printer.
export const SIZES = { pro: [179.6, 239.6], rm2: [157.8, 210.4], a4: [210, 297] };

const TEXT = {
  nl: {
    lined: 'Gelinieerd', grid: 'Ruitjes', dots: 'Stippen', cornell: 'Cornell-notities', meeting: 'Vergadering', day: 'Dagplanner',
    date: 'Datum', subject: 'Onderwerp', present: 'Aanwezig', notes: 'Aantekeningen', actions: 'Actiepunten', who: 'Wie',
    cues: 'Vragen en kernwoorden', summary: 'Samenvatting', priorities: 'Prioriteiten', todo: 'Te doen', title: 'Titel',
  },
  en: {
    lined: 'Lined', grid: 'Grid', dots: 'Dots', cornell: 'Cornell notes', meeting: 'Meeting', day: 'Day planner',
    date: 'Date', subject: 'Subject', present: 'Present', notes: 'Notes', actions: 'Action items', who: 'Who',
    cues: 'Questions and cues', summary: 'Summary', priorities: 'Priorities', todo: 'To do', title: 'Title',
  },
};
const LANGS = Object.keys(TEXT);

// What each template is, for `list`. spacing: the default ruling in mm, null when fixed.
export const TEMPLATES = {
  lined: { spacing: 7, about: 'ruled lines with a margin line' },
  grid: { spacing: 5, about: 'square grid' },
  dots: { spacing: 5, about: 'dot grid' },
  cornell: { spacing: 7, about: 'title and date, cue column, notes, summary box' },
  meeting: { spacing: 7, about: 'subject, date, present; notes; action items with who' },
  day: { spacing: null, about: 'date; hours 07:00-21:00; priorities, to do, notes' },
};

const MM = 72 / 25.4;
const LINE = 0.6; // grey of ruling: light enough that the pen stands out on e-ink
const LABEL = 0.35; // grey of printed labels

// ---------- drawing: one page as PDF content operators, coordinates in mm from top-left ----------
function canvas(w, h) {
  const ops = [];
  const X = (x) => (x * MM).toFixed(2);
  const Y = (y) => ((h - y) * MM).toFixed(2);
  const esc = (s) => s.replace(/[\\()]/g, (c) => '\\' + c);
  return {
    ops, w, h,
    line(x1, y1, x2, y2, { width = 0.5, grey = LINE } = {}) {
      ops.push(`${grey} G ${width} w ${X(x1)} ${Y(y1)} m ${X(x2)} ${Y(y2)} l S`);
    },
    // A zero-length stroke with a round cap is a dot.
    dot(x, y, { size = 1.6, grey = 0.45 } = {}) {
      ops.push(`${grey} G 1 J ${size} w ${X(x)} ${Y(y)} m ${X(x)} ${Y(y)} l S 0 J`);
    },
    rect(x, y, rw, rh, { width = 0.6, grey = LINE } = {}) {
      ops.push(`${grey} G ${width} w ${X(x)} ${Y(y + rh)} ${(rw * MM).toFixed(2)} ${(rh * MM).toFixed(2)} re S`);
    },
    text(x, y, str, { size = 8, bold = false, grey = LABEL } = {}) {
      ops.push(`BT ${grey} g /${bold ? 'F2' : 'F1'} ${size} Tf ${X(x)} ${Y(y)} Td (${esc(str)}) Tj ET`);
    },
  };
}

// Ruled lines from y0 to y1 between x0 and x1.
function rule(c, x0, x1, y0, y1, step) {
  for (let y = y0; y <= y1 + 0.01; y += step) c.line(x0, y, x1, y);
}
// A label with a writing line after it.
function field(c, x, y, x1, label) {
  c.text(x, y, label, { size: 8 });
  c.line(x + label.length * 1.7 + 3, y + 0.8, x1, y + 0.8);
}

// Margins in mm: the left one leaves room for the tablet's toolbar.
const M = { l: 12, r: 8, t: 12, b: 10 };
// Whole cells inside the margins, the leftover split evenly so the grid sits in the middle.
function fit(c, s) {
  const w = c.w - M.l - M.r, h = c.h - M.t - M.b;
  const cols = Math.floor(w / s), rows = Math.floor(h / s);
  return { cols, rows, x0: M.l + (w - cols * s) / 2, y0: M.t + (h - rows * s) / 2 };
}

const DRAW = {
  lined(c, T, s) {
    rule(c, M.l, c.w - M.r, M.t + s, c.h - M.b, s);
    c.line(M.l + 16, M.t, M.l + 16, c.h - M.b, { width: 0.5, grey: 0.5 });
  },
  grid(c, T, s) {
    const { cols, rows, x0, y0 } = fit(c, s);
    const x1 = x0 + cols * s, y1 = y0 + rows * s;
    for (let i = 0; i <= cols; i++) c.line(x0 + i * s, y0, x0 + i * s, y1, { width: 0.35 });
    for (let j = 0; j <= rows; j++) c.line(x0, y0 + j * s, x1, y0 + j * s, { width: 0.35 });
  },
  dots(c, T, s) {
    const { cols, rows, x0, y0 } = fit(c, s);
    for (let i = 0; i <= cols; i++) for (let j = 0; j <= rows; j++) c.dot(x0 + i * s, y0 + j * s);
  },
  cornell(c, T, s) {
    const x1 = c.w - M.r, cue = M.l + (x1 - M.l) * 0.3, sumTop = c.h - M.b - 42;
    field(c, M.l, M.t + 4, cue + 30, T.title);
    field(c, cue + 34, M.t + 4, x1, T.date);
    c.line(M.l, M.t + 9, x1, M.t + 9, { width: 0.8, grey: 0.45 });
    c.text(M.l, M.t + 15, T.cues, { size: 7 });
    c.text(cue + 3, M.t + 15, T.notes, { size: 7 });
    rule(c, cue + 3, x1, M.t + 15 + s, sumTop - 4, s);
    c.line(cue, M.t + 9, cue, sumTop, { width: 0.8, grey: 0.45 });
    c.line(M.l, sumTop, x1, sumTop, { width: 0.8, grey: 0.45 });
    c.text(M.l, sumTop + 6, T.summary, { size: 7 });
    rule(c, M.l, x1, sumTop + 6 + s, c.h - M.b, s);
  },
  meeting(c, T, s) {
    const x1 = c.w - M.r, mid = M.l + (x1 - M.l) * 0.62;
    field(c, M.l, M.t + 4, mid - 4, T.subject);
    field(c, mid, M.t + 4, x1, T.date);
    field(c, M.l, M.t + 12, x1, T.present);
    c.line(M.l, M.t + 17, x1, M.t + 17, { width: 0.8, grey: 0.45 });
    const actTop = c.h - M.b - 58;
    c.text(M.l, M.t + 23, T.notes, { size: 7 });
    rule(c, M.l, x1, M.t + 23 + s, actTop - 4, s);
    c.line(M.l, actTop, x1, actTop, { width: 0.8, grey: 0.45 });
    const who = x1 - 30;
    c.text(M.l, actTop + 6, T.actions, { size: 7 });
    c.text(who + 2, actTop + 6, T.who, { size: 7 });
    for (let y = actTop + 6 + 8; y <= c.h - M.b + 0.01; y += 8) {
      c.rect(M.l, y - 4, 3.5, 3.5);
      c.line(M.l + 6, y, who - 2, y);
      c.line(who + 2, y, x1, y);
    }
  },
  day(c, T) {
    const x1 = c.w - M.r, split = M.l + (x1 - M.l) * 0.58;
    field(c, M.l, M.t + 4, split - 4, T.date);
    c.line(M.l, M.t + 9, x1, M.t + 9, { width: 0.8, grey: 0.45 });
    // Hours: one full line per hour, a dotted half hour between.
    const top = M.t + 14, hours = 15, step = (c.h - M.b - top) / hours;
    for (let i = 0; i <= hours; i++) {
      const y = top + i * step;
      c.line(M.l + 10, y, split - 4, y);
      if (i < hours) {
        c.text(M.l, y + 3.5, `${String(7 + i).padStart(2, '0')}:00`, { size: 7 });
        for (let x = M.l + 10; x < split - 4; x += 2.5) c.dot(x, y + step / 2, { size: 0.6, grey: 0.6 });
      }
    }
    c.line(split, M.t + 9, split, c.h - M.b, { width: 0.8, grey: 0.45 });
    const rx = split + 4;
    let y = top;
    c.text(rx, y + 1, T.priorities, { size: 7 });
    for (let i = 1; i <= 3; i++) { y += 8; c.text(rx, y, `${i}.`, { size: 8 }); c.line(rx + 5, y + 0.8, x1, y + 0.8); }
    y += 14;
    c.text(rx, y, T.todo, { size: 7 });
    for (let i = 0; i < 9; i++) { y += 8; c.rect(rx, y - 3.2, 3.5, 3.5); c.line(rx + 6, y + 0.8, x1, y + 0.8); }
    y += 14;
    c.text(rx, y, T.notes, { size: 7 });
    rule(c, rx, x1, y + 8, c.h - M.b, 7);
  },
};

// ---------- PDF writer: catalog, pages, two base fonts, one content stream per page ----------
export function buildPdf(name, { size = 'pro', pages = 1, spacing, lang = 'en' } = {}) {
  if (!TEMPLATES[name]) throw new Error(`unknown template: ${name} (have: ${Object.keys(TEMPLATES).join(', ')})`);
  if (!SIZES[size]) throw new Error(`unknown size: ${size} (have: ${Object.keys(SIZES).join(', ')})`);
  if (!TEXT[lang]) throw new Error(`unknown language: ${lang} (have: ${LANGS.join(', ')})`);
  if (!Number.isInteger(pages) || pages < 1 || pages > 200) throw new Error('pages must be a whole number from 1 to 200');
  const s = spacing ?? TEMPLATES[name].spacing;
  if (s != null && !(s >= 3 && s <= 20)) throw new Error('spacing must be between 3 and 20 mm');
  const [w, h] = SIZES[size];
  const c = canvas(w, h);
  DRAW[name](c, TEXT[lang], s);
  const stream = c.ops.join('\n');

  const objs = [];
  objs[1] = '<< /Type /Catalog /Pages 2 0 R >>';
  const kids = [];
  for (let i = 0; i < pages; i++) kids.push(`${5 + i * 2} 0 R`);
  objs[2] = `<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${pages} >>`;
  objs[3] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>';
  objs[4] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>';
  const box = `[0 0 ${(w * MM).toFixed(2)} ${(h * MM).toFixed(2)}]`;
  for (let i = 0; i < pages; i++) {
    const p = 5 + i * 2;
    objs[p] = `<< /Type /Page /Parent 2 0 R /MediaBox ${box} /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${p + 1} 0 R >>`;
    // Every page shares the same drawing; a separate stream per page keeps each page editable.
    objs[p + 1] = `<< /Length ${Buffer.byteLength(stream, 'latin1')} >>\nstream\n${stream}\nendstream`;
  }
  let out = '%PDF-1.4\n%\xe2\xe3\xcf\xd3\n';
  const offsets = [];
  for (let n = 1; n < objs.length; n++) {
    offsets[n] = Buffer.byteLength(out, 'latin1');
    out += `${n} 0 obj\n${objs[n]}\nendobj\n`;
  }
  const xref = Buffer.byteLength(out, 'latin1');
  out += `xref\n0 ${objs.length}\n0000000000 65535 f \n`;
  for (let n = 1; n < objs.length; n++) out += `${String(offsets[n]).padStart(10, '0')} 00000 n \n`;
  out += `trailer\n<< /Size ${objs.length} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, 'latin1');
}

// The document title on the tablet: the file name without .pdf.
export function title(name, { size = 'pro', spacing, lang = 'en' } = {}) {
  const s = spacing ?? TEMPLATES[name].spacing;
  const ruling = s != null && ['lined', 'grid', 'dots'].includes(name) ? ` ${String(s).replace('.', ',')} mm` : '';
  return `${TEXT[lang][name]}${ruling}${size === 'pro' ? '' : ` (${size === 'a4' ? 'A4' : 'rM2'})`}`;
}

// ---------- CLI ----------
function die(msg, code = 1) { console.error(`rm-template: ${msg}`); process.exit(code); }

function brainLocale() {
  const f = process.env.AGENTBRAIN_BRAIN_JSON || path.join(HERE, '..', '..', '..', '..', 'brain.json');
  try { return String(JSON.parse(fs.readFileSync(f, 'utf8')).defaultLocale || '').slice(0, 2); } catch { return ''; }
}
function resolveLang(flag) {
  const pick = [flag, (process.env.AGENTBRAIN_LOCALE || '').slice(0, 2), brainLocale()].find(Boolean);
  if (!pick) die(`no language set: pass --lang ${LANGS.join('|')} (ask the owner which language the labels should be in)`);
  if (!LANGS.includes(pick)) die(`language ${pick} has no labels yet; use one of ${LANGS.join(', ')} or add it to TEXT`);
  return pick;
}

function main(argv) {
  const [cmd, which, ...rest] = argv;
  if (cmd === 'list') {
    for (const [n, t] of Object.entries(TEMPLATES)) console.log(`${n.padEnd(8)} ${t.about}${t.spacing ? ` (default ${t.spacing} mm)` : ''}`);
    return;
  }
  if (cmd !== 'make' || !which) die('usage: rm-template.mjs list | make <name>|all [--size pro|rm2|a4] [--pages N] [--spacing MM] [--lang nl|en] [--out DIR]', 2);
  const opt = { size: 'pro', pages: 10, out: '.', lang: '' };
  for (const a of rest) {
    const m = a.match(/^--(size|pages|spacing|lang|out)=(.+)$/);
    if (!m) die(`unknown option: ${a} (write options as --name=value)`, 2);
    opt[m[1]] = ['pages', 'spacing'].includes(m[1]) ? Number(m[2]) : m[2];
  }
  const lang = resolveLang(opt.lang);
  const names = which === 'all' ? Object.keys(TEMPLATES) : [which];
  fs.mkdirSync(opt.out, { recursive: true });
  for (const n of names) {
    try {
      // `all` with a spacing only applies it where the template has a ruling.
      const spacing = TEMPLATES[n]?.spacing == null ? undefined : opt.spacing;
      const pdf = buildPdf(n, { size: opt.size, pages: opt.pages, spacing, lang });
      const file = path.join(opt.out, `${title(n, { size: opt.size, spacing, lang })}.pdf`);
      fs.writeFileSync(file, pdf);
      console.log(file);
    } catch (e) { die(e.message); }
  }
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main(process.argv.slice(2));

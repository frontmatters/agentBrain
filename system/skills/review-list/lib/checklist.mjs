// SPDX-License-Identifier: Apache-2.0
// The checklist markdown is the single source of a review list. This module reads it, gives every
// item a stable id, and writes answers back into a copy. Pure: strings in, strings or objects out;
// no files, no DOM.
//
// The shape it reads:
//   # Title
//   intro paragraphs (and plain "- " lists)
//   ## Heading            a group; "### Subheading" a group one level down
//   - [ ] item text       an item; "[x]", "[!]" and "[?]" are read as items too (an answered copy)
//     wrapped line        an indented line continues the item
//     > note              an indented quote is a note (read.mjs --apply writes these); not item text
//   A leading "---" frontmatter block is skipped.
import { createHash } from 'node:crypto';

export { exportMarkdown, exportJson, fromJson, verdictList, countAnswered } from './export.mjs';

const squash = (s) => String(s).replace(/\s+/g, ' ').trim();

/**
 * A short hash of the heading path plus the item text. It survives a rebuild, and changes when the
 * item is edited (an edited statement is a new question; its old answer no longer applies). The
 * heading path is "<h2> / <h3>", so the same sentence under two headings gets two ids.
 */
export function itemId(text, heading = '') {
  return createHash('sha1').update(`${squash(heading)}\n${squash(text)}`).digest('hex').slice(0, 8);
}

// Items that expect words rather than a tick: a question, a blank to fill in, or a proposal the
// author made for the counterpart ("(voorstel, graag bevestigen)", "(proposal, please confirm)").
export const DEFAULT_ASK_NOTE = [/\?$/, /in te vullen/i, /\((?:voorstel|proposal)\b[^)]*\)/i];

/** Does this item ask for a note? `pattern` (a RegExp or a string) replaces the default rule. */
export function askNote(text, pattern) {
  const t = squash(text);
  if (pattern) return (pattern instanceof RegExp ? pattern : new RegExp(pattern, 'i')).test(t);
  return DEFAULT_ASK_NOTE.some((re) => re.test(t));
}

const ITEM = /^ {0,3}[-*+]\s+\[( |x|X|!|\?)\]\s+(.*)$/;
const BULLET = /^ {0,3}[-*+]\s+(.*)$/;
const HEADING = /^(#{1,6})\s+(.*?)\s*#*\s*$/;
const NOTE_LINE = /^\s{2,}>/;
const CONTINUATION = /^\s{2,}\S/;

/**
 * Read the checklist. Returns { title, intro, groups } where intro and each group's intro are
 * blocks ({ type: 'p', text } or { type: 'ul', items }) in source order, and each item carries
 * { id, text, askNote, line } (line: its 0-based line in the source, for applyAnswers).
 */
export function parseChecklist(markdown, { askNotePattern } = {}) {
  const lines = String(markdown).replace(/\r\n?/g, '\n').split('\n');
  const doc = { title: '', intro: [], groups: [] };
  let group = null;
  let h2 = '';
  let h3 = '';
  let para = null;     // the paragraph being collected
  let list = null;     // the plain list being collected
  let item = null;     // the item whose continuation lines may follow
  const seen = new Map();
  // A leading YAML frontmatter block (a checklist kept as a vault note) is metadata, not content.
  const fmEnd = lines[0] === '---' ? lines.indexOf('---', 1) : -1;
  const blocks = () => (group ? group.intro : doc.intro);
  const close = () => { para = null; list = null; item = null; };
  const ensureGroup = () => {
    if (!group) { group = { heading: '', level: 2, intro: [], items: [] }; doc.groups.push(group); }
    return group;
  };
  const finishItem = () => {
    if (!item) return;
    const text = squash(item.parts.join(' '));
    const base = itemId(text, `${h2} / ${h3}`);
    const n = (seen.get(base) || 0) + 1;
    seen.set(base, n);
    item.target.push({ id: n === 1 ? base : `${base}-${n}`, text, askNote: askNote(text, askNotePattern), line: item.line });
    item = null;
  };

  lines.forEach((raw, i) => {
    if (i <= fmEnd) return;
    if (item && NOTE_LINE.test(raw)) return;                      // an answered copy's note
    if (item && CONTINUATION.test(raw)) { item.parts.push(raw.trim()); return; }
    finishItem();
    const line = raw.trimEnd();
    if (!line.trim()) { close(); return; }
    const h = HEADING.exec(line);
    if (h) {
      close();
      const level = h[1].length;
      const text = squash(h[2]);
      if (level === 1 && !doc.title) { doc.title = text; return; }
      if (level === 1) { blocks().push({ type: 'p', text }); return; }
      if (level === 2) { h2 = text; h3 = ''; } else { h3 = text; }
      group = { heading: text, level: level === 2 ? 2 : 3, intro: [], items: [] };
      doc.groups.push(group);
      return;
    }
    const m = ITEM.exec(line);
    if (m) {
      para = null; list = null;
      item = { parts: [m[2]], line: i, target: ensureGroup().items };
      return;
    }
    const b = BULLET.exec(line);
    if (b) {
      para = null;
      if (!list) { list = { type: 'ul', items: [] }; blocks().push(list); }
      list.items.push(squash(b[1]));
      return;
    }
    if (list && CONTINUATION.test(raw)) { list.items[list.items.length - 1] += ` ${line.trim()}`; return; }
    list = null;
    const text = line.trim().replace(/^>\s?/, '');
    if (para) para.text = `${para.text} ${text}`;
    else { para = { type: 'p', text }; blocks().push(para); }
  });
  finishItem();
  return doc;
}

const MARK = { yes: 'x', no: '!', unsure: '?' };

/**
 * Write answers into a copy of the checklist: "[x]" for the first verdict, "[!]" for the second,
 * "[?]" for the third, "[ ]" for an item still open, and the note as indented quote lines under
 * the item. Earlier note lines under an item are replaced, so applying twice gives the same text.
 * Returns { markdown, applied, unmatched } where unmatched lists answered ids the checklist no
 * longer has (an item edited since the page was built).
 */
export function applyAnswers(markdown, state, { noteLabel = 'Note', askNotePattern } = {}) {
  const doc = parseChecklist(markdown, { askNotePattern });
  const byLine = new Map();
  for (const g of doc.groups) for (const it of g.items) byLine.set(it.line, it);
  const lines = String(markdown).replace(/\r\n?/g, '\n').split('\n');
  const out = [];
  let applied = 0;
  let pending = null;   // note lines of the item above, written after its last continuation line
  const known = new Set();
  const flush = () => { if (pending) out.push(...pending); pending = null; };
  lines.forEach((line, i) => {
    if (pending && NOTE_LINE.test(line)) return;                  // an earlier note: replaced
    if (pending && CONTINUATION.test(line)) { out.push(line); return; }
    flush();
    const it = byLine.get(i);
    if (!it) { out.push(line); return; }
    known.add(it.id);
    const a = state[it.id] || {};
    out.push(line.replace(/\[( |x|X|!|\?)\]/, `[${MARK[a.verdict] || ' '}]`));
    const note = String(a.note || '').trim();
    const indent = `${(/^\s*/.exec(line) || [''])[0]}  `;
    pending = note ? note.split(/\r?\n/).map((l, n) => `${indent}> ${n === 0 ? `${noteLabel}: ` : ''}${l}`.trimEnd()) : [];
    if (MARK[a.verdict] || note) applied += 1;
  });
  flush();
  const unmatched = Object.keys(state).filter((id) => !known.has(id) && (state[id]?.verdict || state[id]?.note));
  return { markdown: out.join('\n'), applied, unmatched };
}

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
export const escapeHtml = (s) => String(s).replace(/[&<>"']/g, (c) => ESC[c]);

/**
 * Inline markdown to HTML for the page: `code`, **bold**, *em* / _em_, and [text](url) with an
 * http(s), mailto or relative url. Everything is escaped first; any other scheme stays plain text.
 */
export function inlineHtml(text) {
  const codes = [];
  let s = escapeHtml(text).replace(/`([^`]+)`/g, (_, c) => { codes.push(c); return `\u0000${codes.length - 1}\u0000`; });
  s = s.replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (m, label, url) => {
    const u = url.replace(/&amp;/g, '&');
    if (/^[a-z][\w+.-]*:/i.test(u) && !/^(https?|mailto):/i.test(u)) return m;   // javascript:, data: and the like
    return `<a href="${escapeHtml(u)}" rel="noopener noreferrer">${label}</a>`;
  });
  s = s.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>').replace(/(^|[^\w*])\*([^*\s][^*]*)\*/g, '$1<em>$2</em>').replace(/(^|[^\w])_([^_\s][^_]*)_(?!\w)/g, '$1<em>$2</em>');
  return s.replace(/\u0000(\d+)\u0000/g, (_, n) => `<code>${codes[Number(n)]}</code>`);
}

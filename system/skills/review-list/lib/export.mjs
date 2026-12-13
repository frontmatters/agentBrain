// SPDX-License-Identifier: Apache-2.0
// The answers a counterpart hands back from a review list: as markdown for a person, as JSON for
// read.mjs. Pure functions, no DOM and no Node APIs, so the page (build.mjs inlines this file)
// and read.mjs produce the same text from the same answers.
//
//   doc:   { title, intro, groups: [{ heading, level, items: [{ id, text, askNote }] }] }
//   state: { [itemId]: { verdict: 'yes'|'no'|'unsure', note, at } }
//   meta:  { pageId, title?, lang, file?, at, verdicts: [{ key, label }] }
import { textFor, VERDICT_KEYS } from './text.mjs';

/** Labels ("Klopt,Klopt niet") as [{ key, label }]; two or three, in the order yes, no, unsure. */
export function verdictList(labels) {
  const list = (Array.isArray(labels) ? labels : String(labels).split(',')).map((l) => String(l).trim()).filter(Boolean);
  if (list.length < 2 || list.length > 3) throw new Error(`verdicts: give two or three labels, got ${list.length}`);
  return list.map((label, i) => ({ key: VERDICT_KEYS[i], label }));
}

const dateLabel = (at, lang) => {
  const d = new Date(at);
  if (Number.isNaN(d.getTime())) return String(at || '');
  // UTC, so the page and read.mjs print the same day for the same moment.
  return d.toLocaleDateString(textFor(lang).locale, { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' });
};

/** How many items carry a verdict. A note alone does not answer a statement: it still waits for a tick. */
export function countAnswered(doc, state, verdicts) {
  const keys = new Set(verdicts.map((v) => v.key));
  return doc.groups.reduce((n, g) => n + g.items.filter((it) => keys.has(state[it.id]?.verdict)).length, 0);
}

/**
 * The markdown the page copies and downloads, and read.mjs prints. It names the page (id and
 * file) and every item (its text and its id), so an answer pasted into a chat hours later still
 * says what it answers.
 */
export function exportMarkdown(state, doc, meta) {
  const T = textFor(meta.lang);
  const label = Object.fromEntries(meta.verdicts.map((v) => [v.key, v.label]));
  const total = doc.groups.reduce((n, g) => n + g.items.length, 0);
  const lines = [
    `# ${meta.title || doc.title}`,
    '',
    `${T.exportPage}: ${meta.pageId}${meta.file ? ` (${meta.file})` : ''}`,
    `${T.exportDate}: ${dateLabel(meta.at, meta.lang)}`,
    T.count(countAnswered(doc, state, meta.verdicts), total),
  ];
  for (const g of doc.groups) {
    if (!g.items.length) continue;
    lines.push('');
    if (g.heading) lines.push(`${'#'.repeat(g.level)} ${g.heading}`, '');
    for (const it of g.items) {
      const a = state[it.id] || {};
      lines.push(`- ${label[a.verdict] || T.exportOpen}: ${it.text} \`${it.id}\``);
      const note = String(a.note || '').trim();
      if (note) lines.push(...note.split(/\r?\n/).map((l, i) => (i === 0 ? `  ${T.exportNote}: ${l}` : `  ${l}`)));
    }
  }
  return `${lines.join('\n')}\n`;
}

/** The answers file: self-describing, so read.mjs needs nothing but this file to print the markdown. */
export function exportJson(state, doc, meta) {
  const label = Object.fromEntries(meta.verdicts.map((v) => [v.key, v.label]));
  const total = doc.groups.reduce((n, g) => n + g.items.length, 0);
  return {
    format: 'review-list/1',
    pageId: meta.pageId,
    title: meta.title || doc.title,
    lang: meta.lang,
    file: meta.file || null,
    at: meta.at,
    verdicts: meta.verdicts,
    answered: countAnswered(doc, state, meta.verdicts),
    total,
    groups: doc.groups.filter((g) => g.items.length).map((g) => ({
      heading: g.heading,
      level: g.level,
      items: g.items.map((it) => {
        const a = state[it.id] || {};
        return { id: it.id, text: it.text, verdict: label[a.verdict] ? a.verdict : null, label: label[a.verdict] || null, note: String(a.note || '').trim(), at: a.at || null };
      }),
    })),
  };
}

/** The other way round: an answers file back to the doc, state and meta that produced it. */
export function fromJson(json) {
  if (!json || json.format !== 'review-list/1') throw new Error('not a review-list answers file (format review-list/1)');
  const verdicts = verdictList((json.verdicts || []).map((v) => v.label));
  const doc = { title: json.title, intro: [], groups: (json.groups || []).map((g) => ({ heading: g.heading, level: g.level, items: g.items.map((it) => ({ id: it.id, text: it.text })) })) };
  const state = {};
  for (const g of json.groups || []) for (const it of g.items) {
    if (it.verdict || it.note) state[it.id] = { verdict: it.verdict || '', note: it.note || '', at: it.at || '' };
  }
  return { doc, state, meta: { pageId: json.pageId, title: json.title, lang: json.lang, file: json.file, at: json.at, verdicts } };
}

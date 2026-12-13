// SPDX-License-Identifier: Apache-2.0
// review-list in the browser: turns the rendered checklist into a review page. Per item two or
// three verdict pills and a note; a counter with a filter; a hand-back block (at the top and at
// the end) that copies the answers as text or downloads them as .md and .json; a clear that needs
// a second click. Without JavaScript the list stays a plain checklist.
//
// Nothing leaves the browser: answers sit in localStorage under rl:<page-id>, nothing is fetched or
// sent, and a download is a Blob URL. No inline handlers, no eval: build.mjs bundles this file with
// lib/text.mjs and lib/export.mjs into one classic script, inline in the standalone page and as
// <name>.js for --embed (so it runs under script-src 'self').
//
// The page tells this script what it is through <script type="application/json" data-rl-config>:
// { pageId, title, lang, file, verdicts: [{ key, label }], sendTo, doc }.
import { textFor } from './lib/text.mjs';
import { exportMarkdown, exportJson, countAnswered } from './lib/export.mjs';

const WIPE_MS = 5000;     // how long the second click of "clear" stays armed
const STATUS_MS = 6000;   // how long a status sentence stays

const el = (tag, attrs = {}, ...kids) => {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  node.append(...kids);
  return node;
};

function initTheme(pageId) {
  // Three-state switch (system, light, dark), the register's pattern: "auto" removes the stamp so
  // prefers-color-scheme decides again. The early inline stamp in <head> reads the same key.
  const buttons = [...document.querySelectorAll('[data-theme-choice]')];
  if (!buttons.length) return;
  const key = `rl:${pageId}-theme`;
  const set = (choice) => {
    if (choice === 'auto') document.documentElement.removeAttribute('data-theme');
    else document.documentElement.setAttribute('data-theme', choice);
    try { localStorage.setItem(key, choice); } catch { /* private mode */ }
    for (const b of buttons) b.setAttribute('aria-pressed', String(b.dataset.themeChoice === choice));
  };
  for (const b of buttons) b.addEventListener('click', () => set(b.dataset.themeChoice));
  let saved = 'auto';
  try { saved = localStorage.getItem(key) || 'auto'; } catch { /* private mode */ }
  set(['auto', 'light', 'dark'].includes(saved) ? saved : 'auto');
}

function init() {
  const root = document.querySelector('.rl[data-rl]');
  const configNode = root?.querySelector('script[data-rl-config]');
  if (!root || !configNode) return;
  const config = JSON.parse(configNode.textContent);
  const T = textFor(config.lang);
  const { verdicts, doc, pageId } = config;
  const VKEYS = new Set(verdicts.map((v) => v.key));
  const KEY = `rl:${pageId}`;
  const items = [...root.querySelectorAll('li[data-rl-item]')];
  initTheme(pageId);
  if (!items.length) return;

  // ---- state ------------------------------------------------------------------------------------
  const load = () => {
    try {
      const raw = JSON.parse(localStorage.getItem(KEY));
      if (!raw || typeof raw !== 'object') return {};
      const out = {};
      for (const [id, a] of Object.entries(raw)) {
        if (!a || typeof a !== 'object') continue;
        const verdict = VKEYS.has(a.verdict) ? a.verdict : '';
        const note = typeof a.note === 'string' ? a.note : '';
        if (verdict || note) out[id] = { verdict, note, at: typeof a.at === 'string' ? a.at : '' };
      }
      return out;
    } catch { return {}; }
  };
  const state = load();
  const save = () => { try { localStorage.setItem(KEY, JSON.stringify(state)); } catch { /* private mode: answers stay in memory */ } };
  const answer = (id) => state[id] || {};
  const patch = (id, change) => {
    const next = { verdict: '', note: '', ...state[id], ...change, at: new Date().toISOString() };
    if (!next.verdict && !next.note) delete state[id]; else state[id] = next;
    save();
  };

  // Headings with their items, in page order, for the filter (a heading hides with its items).
  const sections = [];
  for (const node of root.querySelectorAll('.rl-list h2, .rl-list h3, li[data-rl-item]')) {
    if (node.matches('h2, h3')) sections.push({ level: Number(node.tagName[1]), node, items: [] });
    else sections.at(-1)?.items.push(node);
  }

  // ---- per item ---------------------------------------------------------------------------------
  const rows = new Map();
  const grow = (ta) => { ta.style.height = 'auto'; ta.style.height = `${ta.scrollHeight + 2}px`; };

  for (const li of items) {
    const id = li.dataset.rlItem;
    const text = li.querySelector('.rl-item__text');
    text.id = `rl-${id}-t`;
    const pills = el('div', { class: 'rl-pills', role: 'group', 'aria-labelledby': text.id });
    const buttons = verdicts.map((v) => {
      const b = el('button', { type: 'button', class: 'rl-pill', 'aria-pressed': 'false', 'data-verdict': v.key }, v.label);
      pills.append(b);
      return b;
    });
    const toggle = el('button', { type: 'button', class: 'rl-link', 'aria-expanded': 'false', 'aria-controls': `rl-${id}-n` }, T.addNote);
    const ta = el('textarea', { id: `rl-${id}-ta`, rows: '2', 'aria-describedby': text.id });
    const noteBox = el('div', { class: 'rl-note', id: `rl-${id}-n`, hidden: '' }, el('label', { for: ta.id }, T.note), ta);
    li.append(pills, el('div', { class: 'rl-more' }, toggle, noteBox));

    const row = { buttons, toggle, noteBox, ta, ask: li.dataset.askNote === '1', manual: false };
    rows.set(id, row);
    for (const b of buttons) {
      b.addEventListener('click', () => {
        patch(id, { verdict: answer(id).verdict === b.dataset.verdict ? '' : b.dataset.verdict });
        paintRow(id);
        paintCount();
      });
    }
    toggle.addEventListener('click', () => { row.manual = true; paintRow(id); ta.focus(); });
    ta.addEventListener('input', () => { patch(id, { note: ta.value }); grow(ta); paintCount(); });
  }

  // The note is open when the item asks for one, when the verdict is "no" or "unsure", when there
  // is text in it, or when the counterpart opened it.
  function paintRow(id) {
    const row = rows.get(id);
    const a = answer(id);
    for (const b of row.buttons) b.setAttribute('aria-pressed', String(b.dataset.verdict === a.verdict));
    const open = row.ask || row.manual || Boolean(a.note) || a.verdict === 'no' || a.verdict === 'unsure';
    if (row.ta.value !== (a.note || '')) row.ta.value = a.note || '';
    row.noteBox.hidden = !open;
    row.toggle.hidden = open;
    row.toggle.setAttribute('aria-expanded', String(open));
    if (open) grow(row.ta);
  }

  // ---- counter and filter -----------------------------------------------------------------------
  const counter = el('p', { class: 'rl-count', 'aria-live': 'polite' });
  let filter = 'all';
  let shownCount = items.length;
  const paintCount = () => {
    counter.textContent = T.count(countAnswered(doc, state, verdicts), items.length) + (filter === 'all' ? '' : T.shown(shownCount));
  };

  // Applied on a click only, not on every answer: an item does not vanish from under the cursor.
  function applyFilter() {
    shownCount = 0;
    for (const li of items) {
      const done = VKEYS.has(answer(li.dataset.rlItem).verdict);
      li.hidden = (filter === 'open' && done) || (filter === 'done' && !done);
      if (!li.hidden) shownCount += 1;
    }
    // A heading stays while any item below it (up to the next heading of its level or higher) shows.
    sections.forEach((s, i) => {
      let any = false;
      for (let j = i; j < sections.length && (j === i || sections[j].level > s.level); j += 1) any ||= sections[j].items.some((x) => !x.hidden);
      s.node.hidden = filter !== 'all' && !any;
    });
    for (const b of filterPills) b.setAttribute('aria-pressed', String(b.dataset.filter === filter));
    paintCount();
  }
  const filterPills = ['all', 'open', 'done'].map((value, i) => el('button', { type: 'button', class: 'rl-pill', 'aria-pressed': String(value === 'all'), 'data-filter': value }, T.filters[i]));
  for (const b of filterPills) b.addEventListener('click', () => { filter = b.dataset.filter; applyFilter(); });
  const filterId = `rl-${pageId}-filter`;
  const filterGroup = el('div', { class: 'rl-filter', role: 'group', 'aria-labelledby': filterId },
    el('span', { id: filterId, class: 'rl-filter__label' }, T.filterLabel), el('div', { class: 'rl-pills' }, ...filterPills));

  // ---- hand back --------------------------------------------------------------------------------
  const blocks = [];
  const wipeButtons = [];
  let wipeTimer = 0;
  let armed = false;
  let statusTimer = 0;
  // One moment per hand-back, so the .md and the .json of one download carry the same date.
  const meta = (at) => ({ pageId, title: config.title, lang: config.lang, file: config.file, at, verdicts });

  function say(block, message) {
    for (const b of blocks) b.status.textContent = '';
    block.status.textContent = message;
    clearTimeout(statusTimer);
    statusTimer = setTimeout(() => { block.status.textContent = ''; }, STATUS_MS);
  }

  function saveFile(name, type, content) {
    const url = URL.createObjectURL(new Blob([content], { type }));
    const a = el('a', { href: url, download: name });
    a.hidden = true;
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  }

  async function copy(block) {
    const text = exportMarkdown(state, doc, meta(new Date().toISOString()));
    try {
      await navigator.clipboard.writeText(text);
      block.fallback.hidden = true;
      say(block, T.copied);
      return;
    } catch { /* refused or unavailable (file://, an old browser): select the text instead */ }
    block.fallback.hidden = false;
    block.fallback.value = text;
    block.fallback.focus();
    block.fallback.select();
    let ok = false;
    try { ok = document.execCommand('copy'); } catch { /* ignore */ }
    say(block, ok ? T.copied : T.copyFallback);
  }

  function download(block) {
    const at = new Date().toISOString();
    const name = `${pageId}.answers-${at.slice(0, 10)}`;
    saveFile(`${name}.md`, 'text/markdown;charset=utf-8', exportMarkdown(state, doc, meta(at)));
    setTimeout(() => saveFile(`${name}.json`, 'application/json', `${JSON.stringify(exportJson(state, doc, meta(at)), null, 2)}\n`), 250);
    say(block, T.downloaded);
  }

  function disarm() {
    clearTimeout(wipeTimer);
    for (const b of wipeButtons) b.textContent = T.wipe;
    armed = false;
  }

  function wipe(block) {
    if (!armed) {
      armed = true;
      for (const b of wipeButtons) b.textContent = T.wipeSure;
      clearTimeout(wipeTimer);
      wipeTimer = setTimeout(disarm, WIPE_MS);
      return;
    }
    disarm();
    for (const k of Object.keys(state)) delete state[k];
    save();
    for (const row of rows.values()) row.manual = false;
    for (const id of rows.keys()) paintRow(id);
    paintCount();
    say(block, T.wiped);
  }

  function sendLine() {
    const to = String(config.sendTo || '').trim();
    const p = el('p', { class: 'rl-handback__mail' });
    if (!to) { p.append(T.sendDefault); return p; }
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(to)) { p.append(to); return p; }
    const [before, after] = T.mailTo(to).split(to);
    p.append(before, el('a', { href: `mailto:${to}` }, to), after);
    return p;
  }

  function makeBlock(kind) {
    const headingId = `rl-${pageId}-handback`;
    const heading = kind === 'end' ? el('h2', { id: headingId }, T.handback) : el('p', { class: 'rl-handback__title' }, T.handback);
    const block = {
      status: el('p', { class: 'rl-handback__status', role: 'status' }),
      fallback: el('textarea', { class: 'rl-handback__fallback', readonly: '', rows: '6', 'aria-label': T.fallbackLabel }),
    };
    block.fallback.hidden = true;
    const wipeBtn = el('button', { type: 'button', class: 'rl-link rl-wipe' }, T.wipe);
    wipeButtons.push(wipeBtn);
    const copyBtn = el('button', { type: 'button', class: 'rl-btn rl-btn--primary', 'data-rl-action': 'copy' }, T.copy);
    const dlBtn = el('button', { type: 'button', class: 'rl-btn', 'data-rl-action': 'download' }, T.download);
    copyBtn.addEventListener('click', () => copy(block));
    dlBtn.addEventListener('click', () => download(block));
    wipeBtn.addEventListener('click', () => wipe(block));
    // One landmark only: the end block is a labelled section, the repeat at the top a plain div.
    block.node = el(kind === 'end' ? 'section' : 'div', { class: `rl-handback rl-handback--${kind}`, ...(kind === 'end' ? { 'aria-labelledby': headingId } : {}) },
      heading,
      el('div', { class: 'rl-handback__actions' }, copyBtn, dlBtn),
      sendLine(), block.status, block.fallback,
      el('p', { class: 'rl-handback__wipe' }, wipeBtn));
    blocks.push(block);
    return block.node;
  }

  // ---- put it on the page -----------------------------------------------------------------------
  const tools = el('div', { class: 'rl-tools' }, el('p', { class: 'rl-hint' }, T.hint(verdicts.map((v) => v.label))), counter, filterGroup);
  root.querySelector('.rl-head').append(el('p', { class: 'rl-local' }, T.kept), tools, makeBlock('top'));
  root.querySelector('.rl-list').after(makeBlock('end'));
  root.classList.add('rl--live');

  for (const id of rows.keys()) paintRow(id);
  applyFilter();

  let frame = 0;
  window.addEventListener('resize', () => {
    cancelAnimationFrame(frame);
    frame = requestAnimationFrame(() => { for (const row of rows.values()) if (!row.noteBox.hidden) grow(row.ta); });
  });
}

if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
else init();

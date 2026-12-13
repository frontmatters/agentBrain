// SPDX-License-Identifier: Apache-2.0
// lib/checklist.mjs and lib/export.mjs: parser, ids, ask-note rule, export, answers file, apply.
// Run: node --test system/skills/review-list/test/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { parseChecklist, itemId, askNote, exportMarkdown, exportJson, fromJson, applyAnswers, verdictList, inlineHtml, countAnswered } from '../lib/checklist.mjs';

const NL = fs.readFileSync(new URL('./fixtures/checklist-nl.md', import.meta.url), 'utf8');
const EN = fs.readFileSync(new URL('./fixtures/checklist-en.md', import.meta.url), 'utf8');
const ids = (doc) => doc.groups.flatMap((g) => g.items.map((i) => i.id));

test('itemId: stable for the same text and heading, new for an edited text or another heading', () => {
  assert.equal(itemId('Adres: Voorbeeldstraat 1', 'Contact / '), itemId('Adres: Voorbeeldstraat 1', 'Contact / '));
  assert.equal(itemId('Adres:  Voorbeeldstraat\n1', 'Contact / '), itemId('Adres: Voorbeeldstraat 1', 'Contact / '), 'whitespace does not matter');
  assert.notEqual(itemId('Adres: Voorbeeldstraat 1', 'Contact / '), itemId('Adres: Voorbeeldstraat 2', 'Contact / '));
  assert.notEqual(itemId('Adres: Voorbeeldstraat 1', 'Contact / '), itemId('Adres: Voorbeeldstraat 1', 'Privacy / '));
  assert.match(itemId('x', 'y'), /^[0-9a-f]{8}$/);
});

test('askNote: a question, a blank to fill in, or a proposal asks for a note; a plain statement does not', () => {
  assert.equal(askNote('Heeft u een kapster?'), true);
  assert.equal(askNote('Bedrag: in te vullen.'), true);
  assert.equal(askNote('Gerda doet het. (voorstel, graag bevestigen)'), true);
  assert.equal(askNote('A free first meeting. (proposal, please confirm)'), true);
  assert.equal(askNote('KvK-nummer 12345678. Voettekst.'), false);
  assert.equal(askNote('Wat is dit? Het staat op de startpagina.'), false, 'a question mark mid-text is not the end');
  assert.equal(askNote('Een voorstel zonder haakjes'), false, 'only a parenthesised marker counts');
});

test('askNote: a custom pattern replaces the default rule', () => {
  assert.equal(askNote('Prijs: TBD', /TBD/), true);
  assert.equal(askNote('Heeft u een kapster?', /TBD/), false, 'the default no longer applies');
  assert.equal(askNote('prijs: tbd', 'TBD'), true, 'a string pattern is case-insensitive');
});

test('parseChecklist: title, intro, groups with levels, items, blocks; plain lists are not items', () => {
  const doc = parseChecklist(NL);
  assert.equal(doc.title, 'Wat de website over u zegt: graag bevestigen of corrigeren');
  assert.deepEqual(doc.intro, [{ type: 'p', text: 'Voor Bakkerij Voorbeeld, voordat de nieuwe website live gaat.' }]);
  assert.deepEqual(doc.groups.map((g) => [g.heading, g.level, g.items.length]), [
    ['Waarom deze lijst', 2, 0], ['Op elke pagina', 2, 3], ['Over ons', 2, 3], ['Bestellen', 3, 3], ['Alleen om te weten (geen antwoord nodig)', 2, 0],
  ]);
  assert.match(doc.groups[0].intro[0].text, /^Hieronder staat elke feitelijke bewering .* nog niet bevestigd\.$/, 'a wrapped paragraph is one block');
  assert.deepEqual(doc.groups[4].intro, [{ type: 'ul', items: ["De foto's op de site zijn voorbeeldfoto's tot we eigen beelden hebben."] }]);
  assert.equal(doc.groups[1].items[1].text, 'Telefoonnummer 010 - 123 45 67, ook het **WhatsApp**-nummer.', 'inline markdown is kept in the text');
  assert.deepEqual(doc.groups.flatMap((g) => g.items.filter((i) => i.askNote).map((i) => i.text.slice(0, 12))), ['Het team bes', 'Gerda is uw ', 'Bezorgen kan']);
});

test('parseChecklist: ids are unique, a repeat under one heading gets -2, and a second parse gives the same ids', () => {
  const doc = parseChecklist(NL);
  const all = ids(doc);
  assert.equal(all.length, 9);
  assert.equal(new Set(all).size, 9);
  const order = doc.groups[3].items.map((i) => i.id);
  assert.equal(order[2], `${order[0]}-2`);
  assert.deepEqual(ids(parseChecklist(NL)), all);
  // the heading path is "<h2> / <h3>": an item under ### Bestellen hashes with "Over ons / Bestellen"
  assert.equal(order[0], itemId('Een taart bestelt u uiterlijk twee werkdagen van tevoren.', 'Over ons / Bestellen'));
});

test('parseChecklist: a wrapped item continues on an indented line; an answered copy keeps the same ids', () => {
  const md = '# T\n\n## A\n\n- [ ] Een lange regel\n  die doorloopt.\n- [x] Twee\n  > Toelichting: al gedaan\n- [!] Drie\n- [?] Vier\n';
  const doc = parseChecklist(md);
  assert.deepEqual(doc.groups[0].items.map((i) => i.text), ['Een lange regel die doorloopt.', 'Twee', 'Drie', 'Vier']);
  const fresh = parseChecklist(md.replace(/\[[x!?]\]/g, '[ ]').replace(/ {2}> .*\n/, ''));
  assert.deepEqual(ids(fresh), ids(doc));
});

test('parseChecklist: a leading frontmatter block is not content, and does not move the item lines', () => {
  const md = '---\ndate: 2026-11-19\ntags: [x]\n---\n\n# Titel\n\n- [ ] Een\n';
  const doc = parseChecklist(md);
  assert.equal(doc.title, 'Titel');
  assert.deepEqual(doc.intro, []);
  assert.equal(doc.groups[0].items[0].line, 7);
  assert.equal(applyAnswers(md, { [doc.groups[0].items[0].id]: { verdict: 'yes' } }).markdown, md.replace('[ ]', '[x]'));
});

test('parseChecklist: items before any heading land in a group without heading', () => {
  const doc = parseChecklist('- [ ] Los\n');
  assert.equal(doc.title, '');
  assert.deepEqual(doc.groups.map((g) => [g.heading, g.items.length]), [['', 1]]);
});

const doc = {
  title: 'Wat de website zegt',
  groups: [
    { heading: 'Op elke pagina', level: 2, items: [{ id: 'a1', text: 'Adres: Voorbeeldstraat 1.' }, { id: 'a2', text: 'KvK-nummer 123.' }] },
    { heading: 'Leeg', level: 2, items: [] },
    { heading: 'Bloemen', level: 3, items: [{ id: 'b1', text: 'Een vaste bloemist?' }] },
  ],
};
const meta = { pageId: 'rl-2026-11-19-test', lang: 'nl', file: 'test.html', at: '2026-11-19T10:00:00.000Z', verdicts: verdictList('Klopt,Klopt niet,Weet ik niet') };

test('exportMarkdown: page id and file, date, counter, headings, verdicts with item ids, notes, "nog open"', () => {
  const state = { a1: { verdict: 'no', note: 'Het is nummer 3.\nOok in de voettekst.', at: 't' }, b1: { verdict: 'yes', note: '', at: 't' } };
  assert.equal(exportMarkdown(state, doc, meta), [
    '# Wat de website zegt',
    '',
    'Pagina: rl-2026-11-19-test (test.html)',
    'Datum: 19 november 2026',
    '2 van 3 beantwoord',
    '',
    '## Op elke pagina',
    '',
    '- Klopt niet: Adres: Voorbeeldstraat 1. `a1`',
    '  Toelichting: Het is nummer 3.',
    '  Ook in de voettekst.',
    '- nog open: KvK-nummer 123. `a2`',
    '',
    '### Bloemen',
    '',
    '- Klopt: Een vaste bloemist? `b1`',
    '',
  ].join('\n'));
});

test('exportMarkdown: English labels, and a note without a verdict stays open but keeps the note', () => {
  const md = exportMarkdown({ a2: { note: 'Will check' } }, doc, { ...meta, lang: 'en', verdicts: verdictList('Yes,No,Unsure') });
  assert.match(md, /^Page: rl-2026-11-19-test \(test\.html\)\nDate: 19 November 2026\n0 of 3 answered$/m);
  assert.match(md, /- open: KvK-nummer 123\. `a2`\n {2}Note: Will check\n/);
});

test('countAnswered: verdicts only; a note alone or an unknown verdict does not count', () => {
  assert.equal(countAnswered(doc, { a1: { verdict: 'yes' }, a2: { note: 'x' }, b1: { verdict: 'maybe' }, zz: { verdict: 'yes' } }, meta.verdicts), 1);
});

test('verdictList: two or three labels, keyed by position', () => {
  assert.deepEqual(verdictList('Ja, Nee'), [{ key: 'yes', label: 'Ja' }, { key: 'no', label: 'Nee' }]);
  assert.deepEqual(verdictList(['A', 'B', 'C']).map((v) => v.key), ['yes', 'no', 'unsure']);
  assert.throws(() => verdictList('Alleen'), /two or three/);
  assert.throws(() => verdictList('a,b,c,d'), /two or three/);
});

test('exportJson -> fromJson round trip prints the same markdown', () => {
  const state = { a1: { verdict: 'unsure', note: 'Navragen', at: '2026-11-19T09:00:00.000Z' }, b1: { verdict: 'yes', note: '', at: 'x' } };
  const json = exportJson(state, doc, meta);
  assert.equal(json.format, 'review-list/1');
  assert.equal(json.pageId, 'rl-2026-11-19-test');
  assert.equal(json.answered, 2);
  assert.equal(json.total, 3);
  assert.equal(json.groups.length, 2, 'a group without items is left out');
  assert.deepEqual(json.groups[0].items[0], { id: 'a1', text: 'Adres: Voorbeeldstraat 1.', verdict: 'unsure', label: 'Weet ik niet', note: 'Navragen', at: '2026-11-19T09:00:00.000Z' });
  const back = fromJson(JSON.parse(JSON.stringify(json)));
  assert.equal(exportMarkdown(back.state, back.doc, back.meta), exportMarkdown(state, doc, meta));
  assert.throws(() => fromJson({ pageId: 'x' }), /review-list\/1/);
});

test('applyAnswers: [x] [!] [?] by verdict, notes as indented quotes after a wrapped line, open stays [ ]; twice is the same', () => {
  const md = '# T\n\n## A\n\n- [ ] Een\n  doorloop.\n- [ ] Twee\n- [ ] Drie\n- [ ] Vier\n';
  const d = parseChecklist(md);
  const [a, b, c] = ids(d);
  const state = { [a]: { verdict: 'yes', note: 'Prima.\nTweede regel.' }, [b]: { verdict: 'no', note: '' }, [c]: { verdict: 'unsure', note: '' }, gone: { verdict: 'yes' } };
  const r = applyAnswers(md, state, { noteLabel: 'Toelichting' });
  assert.equal(r.markdown, '# T\n\n## A\n\n- [x] Een\n  doorloop.\n  > Toelichting: Prima.\n  > Tweede regel.\n- [!] Twee\n- [?] Drie\n- [ ] Vier\n');
  assert.equal(r.applied, 3);
  assert.deepEqual(r.unmatched, ['gone']);
  assert.equal(applyAnswers(r.markdown, state, { noteLabel: 'Toelichting' }).markdown, r.markdown, 'applying again changes nothing');
  assert.equal(applyAnswers(r.markdown, {}, {}).markdown, md, 'no answers turns an answered copy back into the source');
});

test('inlineHtml: escapes first, then code, bold, em and safe links only', () => {
  assert.equal(inlineHtml('<b>"x"</b> & y'), '&lt;b&gt;&quot;x&quot;&lt;/b&gt; &amp; y');
  assert.equal(inlineHtml('**vet** en *schuin* en `code <x>`'), '<strong>vet</strong> en <em>schuin</em> en <code>code &lt;x&gt;</code>');
  assert.equal(inlineHtml('[site](https://example.org/a?b=1&c=2)'), '<a href="https://example.org/a?b=1&amp;c=2" rel="noopener noreferrer">site</a>');
  assert.equal(inlineHtml('[mail](mailto:a@example.org)'), '<a href="mailto:a@example.org" rel="noopener noreferrer">mail</a>');
  assert.equal(inlineHtml('[x](javascript:alert(1))'), '[x](javascript:alert(1))');
  assert.equal(inlineHtml('snake_case_name blijft'), 'snake_case_name blijft');
});

test('the English fixture parses: five items, two ask for a note', () => {
  const d = parseChecklist(EN);
  assert.equal(ids(d).length, 5);
  assert.equal(d.groups.flatMap((g) => g.items).filter((i) => i.askNote).length, 2);
});

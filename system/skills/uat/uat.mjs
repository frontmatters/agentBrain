#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// uat: user acceptance testing the owner and the agent both tick off.
//
// One JSON file per round is the truth: per test where, with which account, the steps, what to
// expect and where in the code that comes from, plus a history of verdicts (who, when, where it
// was seen, the verdict, a note, attachments). The page is rendered from it and carries a
// version that goes up with every change. The owner ticks on the page (served live by the
// decision-page skill's serve.mjs, attachments included); the agent ticks with `tick`; `sync`
// takes the owner's answers and attachments into the history.
//
//   uat.mjs new <round.json> --id dp-YYYY-MM-DD-slug --title "…" --subject "…" [--lang nl|en]
//   uat.mjs render <round.json>
//   uat.mjs tick <round.json> <test-id> --by agent|owner --verdict ok|differs|not-tested
//                 --where "<where it was seen>" [--note "…"] [--attach <published path>]
//   uat.mjs sync <round.json>        owner answers + attachments -> history, re-render
//   uat.mjs close <round.json> <test-id> --reason <why>   stop asking, keep the history
//   uat.mjs read <round.json>        one line per test: last verdict of each side
//
// One test list, usable by the owner and by the agent, and reusable.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import crypto from 'node:crypto';
import { createRequire } from 'node:module';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const DP = path.join(HERE, '..', 'decision-page');
const PAGE_ID = /^dp-\d{4}-\d{2}-\d{2}-[a-z0-9-]+$/;
const VERDICTS = ['ok', 'differs', 'not-tested'];
const CHOICE = { o0: 'ok', o1: 'differs', o2: 'not-tested' };
const ITEM = /^[A-Za-z0-9_-]{1,40}$/;

const TEXT = {
  nl: { verdict: { ok: 'Gezien zoals verwacht', differs: 'Wijkt af', 'not-tested': 'Niet getest' }, differsHint: 'Zeg wat u wel zag.',
    steps: 'Stappen', expected: 'Verwacht', source: 'Bron', agent: 'Agent', open: 'Nog niet gecontroleerd', page: 'pagina',
    note: 'Wat zag u', optional: '(optioneel)', answers: 'Uw antwoorden', changes: 'Wijzigingen van deze pagina', copy: 'Kopieer als markdown',
    clear: 'Wissen', account: 'account', where: 'waar', lede: 'Per test: waar, met welk account, de stappen en wat u moet zien, met de bron in de code. Vink af wat u zag; uw keuze, notitie en bijlagen komen direct bij de agent. De controle van de agent staat bij elke test, met waar die het zag.',
    view: 'Weergave', system: 'Systeem', light: 'Licht', dark: 'Donker', first: 'Eerste versie.', before: 'Vooraf',
    ledeClient: 'Per test: waar, de stappen en wat u moet zien. Vink af wat u zag, met een notitie of een schermafbeelding als iets anders is. Klaar? Download onderaan uw antwoorden en stuur dat ene bestand terug.',
    pdfLede: 'Per test: waar, de stappen en wat u moet zien. Kruis aan wat u zag en schrijf erbij wat anders was; nummer uw foto\'s en zet het nummer bij de test.', tester: 'Naam', date: 'Datum', photo: 'Foto nr.', overview: 'Overzicht', legend: 'Per test één vakje: gezien zoals verwacht, wijkt af (schrijf wat u wel zag), niet getest.',
    download: 'Antwoorden downloaden', downloadHint: 'Klaar? Download uw antwoorden en stuur het bestand terug. Bijlagen zitten erin.', attach: 'Bijlage toevoegen', attached: (n) => `${n} bijlage(n)`,
    findings: 'Bevindingen', closed: 'Afgerond', history: 'Wat er gevraagd en geantwoord is', previous: 'Eerder gevraagd', why: 'Waarom aangepast', noteOnly: 'toelichting', by: { agent: 'agent', owner: 'eigenaar', client: 'klant' } },
  en: { verdict: { ok: 'Seen as expected', differs: 'Differs', 'not-tested': 'Not tested' }, differsHint: 'Say what you saw instead.',
    steps: 'Steps', expected: 'Expected', source: 'Source', agent: 'Agent', open: 'Not checked yet', page: 'page',
    note: 'What did you see', optional: '(optional)', answers: 'Your answers', changes: 'Changes to this page', copy: 'Copy as markdown',
    clear: 'Clear', account: 'account', where: 'where', lede: 'Per test: where, with which account, the steps and what you should see, with the source in the code. Tick what you saw; your choice, note and attachments reach the agent at once. The agent\'s own check sits with each test, with where it was seen.',
    view: 'View', system: 'System', light: 'Light', dark: 'Dark', first: 'First version.', before: 'Before you start',
    ledeClient: 'Per test: where, the steps and what you should see. Tick what you saw, with a note or a screenshot when something differs. Done? Download your answers at the bottom and send that one file back.',
    pdfLede: 'Per test: where, the steps and what you should see. Tick what you saw and write down what differed; number your photos and put the number with the test.', tester: 'Name', date: 'Date', photo: 'Photo no.', overview: 'Overview', legend: 'One box per test: seen as expected, differs (write what you saw), not tested.',
    download: 'Download answers', downloadHint: 'Done? Download your answers and send the file back. Attachments are inside it.', attach: 'Add attachment', attached: (n) => `${n} attachment(s)`,
    findings: 'Findings', closed: 'Closed', history: 'What was asked and answered', previous: 'Asked before', why: 'Why it changed', noteOnly: 'note', by: { agent: 'agent', owner: 'owner', client: 'client' } },
};

function die(msg, code = 1) { process.stderr.write(`uat: ${msg}\n`); process.exit(code); }
const esc = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const now = () => new Date().toISOString();
function args(list) {
  const pos = [], opt = {};
  for (let i = 0; i < list.length; i++) {
    if (list[i].startsWith('--')) { opt[list[i].slice(2)] = list[i + 1]; i++; } else pos.push(list[i]);
  }
  return { pos, opt };
}
const load = (f) => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch (e) { die(`cannot read ${f}: ${e.message}`); } };
const save = (f, j) => { fs.writeFileSync(f + '.tmp', JSON.stringify(j, null, 1) + '\n'); fs.renameSync(f + '.tmp', f); };
const bump = (j, text) => { j.version += 1; j.log.push({ version: j.version, at: now(), text }); };

// The page speaks the readers' language (English by default, or the
// language agentBrain is set to, or ask). Order: --lang, then $AGENTBRAIN_LOCALE (the knob
// scripts/lib/_strings.sh reads), then defaultLocale in agentBrain's brain.json. Nothing set:
// refuse, so the agent asks instead of guessing; a silent default would put a Dutch client in
// front of an English page or the other way round.
const LANGS = Object.keys(TEXT);
function brainLocale() {
  const f = process.env.AGENTBRAIN_BRAIN_JSON || path.join(HERE, '..', '..', '..', 'brain.json');
  try { return String(JSON.parse(fs.readFileSync(f, 'utf8')).defaultLocale || '').slice(0, 2); } catch { return ''; }
}
function resolveLang(flag) {
  const pick = [flag, (process.env.AGENTBRAIN_LOCALE || '').slice(0, 2), brainLocale()].find(Boolean);
  if (!pick) die(`no language set: pass --lang ${LANGS.join('|')} (agentBrain has no locale configured; ask the owner which language the readers speak)`);
  if (!LANGS.includes(pick)) die(`language ${pick} has no strings yet; use one of ${LANGS.join(', ')} or add it to TEXT`);
  return pick;
}

// ---------- render ----------
// audience 'owner': the full page, served next to the round. audience 'client': no code paths and
// no agent notes (internal hosts, file names), for someone outside the team. standalone: one
// file that works without a server and without the agent: register.js
// inline, attachments kept in the page and handed back in one answers file.
// A test may carry `group` (a persona, a screen): consecutive tests with the same group sit under one
// heading, and register.js already hides a heading whose tests are all filtered away.
function groupedArticles(tests, article) {
  let last = null; const out = [];
  for (const t of tests) {
    if (t.group && t.group !== last) out.push(`<div class="groep"><h2>${esc(t.group)}</h2>${t.groupIntro ? `<p>${esc(t.groupIntro)}</p>` : ''}</div>`);
    last = t.group || last;
    out.push(article(t));
  }
  return out.join('\n\n');
}
function render(file, { audience = 'owner', standalone = false, out } = {}) {
  const j = load(file);
  const client = audience === 'client';
  const T = TEXT[j.lang] || TEXT.en;
  const tpl = fs.readFileSync(path.join(DP, 'template-register.html'), 'utf8');
  const cut = tpl.indexOf('</style></head><body><main>');
  if (cut < 0) die('decision-page template changed: no head boundary found');
  const head = tpl.slice(0, cut)
    .replace('lang="LANG"', `lang="${esc(j.lang || 'en')}"`)
    .replace('data-page-id="dp-YYYY-MM-DD-SLUG"', `data-page-id="${esc(j.id)}"`)
    .replace('<title>PAGE_TITLE</title>', `<title>${esc(j.title)}</title>`)
    .replace('localStorage.getItem("STORE_KEY-thema")', `localStorage.getItem("dp:${esc(j.id)}-thema")`);
  const radios = (t) => VERDICTS.map((v, i) => `<label class="optie"><input type="radio" name="b-${esc(t.id)}" value="o${i}" data-kort="${esc(T.verdict[v])}"><span><span class="o-kop">${esc(T.verdict[v])}</span>${v === 'differs' ? `<span class="o-uit">${esc(T.differsHint)}</span>` : ''}</span></label>`).join('\n    ');
  const agentLine = (t) => {
    // A verdict on an earlier wording does not answer the current one; it stays in the history.
    const since = (t.previous || []).map((v) => v.until || '').sort().at(-1) || '';
    const a = [...(t.history || [])].reverse().find((h) => h.by === 'agent' && String(h.at) > since);
    if (!a) return `<p class="agent open"><span class="st">${esc(T.open)}</span></p>`;
    const cls = a.verdict === 'ok' ? 'ok' : a.verdict === 'differs' ? 'af' : 'open';
    return `<p class="agent ${cls}"><span class="st">${a.verdict === 'ok' ? '&#10003; ' : ''}${esc(T.verdict[a.verdict])}</span> ${esc(a.at.slice(0, 16).replace('T', ' '))} UTC · ${esc(a.where)}${a.note ? ` · ${esc(a.note)}` : ''}</p>`;
  };
  // Every verdict and note, oldest first: an answered question keeps what was asked and said.
  const historyBlock = (t) => {
    const h = (t.history || []).filter((x) => !(client && x.by === 'agent'));
    if (!h.length) return '';
    return `<details class="geschiedenis"><summary>${esc(T.history)} (${h.length})</summary><ol>${h.map((x) => `<li><span class="wie">${esc(T.by[x.by] || x.by)} · ${esc(String(x.at).slice(0, 16).replace('T', ' '))} UTC · ${esc(x.verdict ? T.verdict[x.verdict] : T.noteOnly)}${x.where && x.by !== 'owner' ? ` · ${esc(x.where)}` : ''}</span>${x.note ? `<span class="noot">${esc(x.note)}</span>` : ''}${(x.attachments || []).map((a) => `<a href="${esc(a)}">${esc(path.basename(a))}</a>`).join(' ')}</li>`).join('')}</ol></details>`;
  };
  // A changed question shows its earlier wording, so an answer to it still reads against what was asked.
  const previousBlock = (t) => (t.previous || []).map((v) => `<details class="eerder"><summary>${esc(T.previous)} · ${esc(v.at)}${v.title ? ` · ${esc(v.title)}` : ''}</summary>${(v.steps || []).length ? `<ol class="stappen">${v.steps.map((x) => `<li>${esc(x)}</li>`).join('')}</ol>` : ''}${v.expected ? `<p><b>${esc(T.expected)}:</b> ${esc(v.expected)}</p>` : ''}${v.why ? `<p class="feit"><b>${esc(T.why)}:</b> ${esc(v.why)}</p>` : ''}</details>`).join('');
  // A closed test is no <article>: register.js counts, filters and exports articles only, so it asks nothing.
  const closedBlock = (t) => `<details class="dicht" data-closed="${esc(t.id)}"><summary><span class="eyebrow"><b>${esc(t.id)}</b> · ${esc(T.closed)} · ${esc(String(t.closed.at).slice(0, 10))}</span><span class="titel">${esc(t.title)}</span><span class="reden">${esc(t.closed.reason)}</span></summary>
  <div class="hoofd"><ol class="stappen">${(t.steps || []).map((s) => `<li>${esc(s)}</li>`).join('')}</ol>
  <div class="verwacht"><b>${esc(T.expected)}:</b> ${esc(t.expected)}</div>
  ${client ? '' : agentLine(t)}${previousBlock(t)}${historyBlock(t)}</div></details>`;
  const findingsSection = (j.findings || []).length && !client ? `<section class="bevindingen"><div class="groep"><h2>${esc(T.findings)}</h2></div>${j.findings.map((f) => `<div class="bevinding"><div class="eyebrow"><b>${esc(f.id)}</b>${f.status ? ` · ${esc(f.status)}` : ''}</div><h3>${esc(f.title)}</h3><p>${esc(f.text)}</p></div>`).join('')}</section>` : '';
  const article = (t) => t.closed ? closedBlock(t) : `<article data-id="${esc(t.id)}" data-titel="${esc(t.title)}">
  <div class="hoofd">
    <div class="eyebrow"><b>${esc(t.id)}</b> · ${esc(t.where)} · ${esc(t.account)}</div>
    <h3>${esc(t.title)}</h3>
    <ol class="stappen">${(t.steps || []).map((s) => `<li>${esc(s)}</li>`).join('')}</ol>
    <div class="verwacht"><b>${esc(T.expected)}:</b> ${esc(t.expected)}</div>
    ${t.facts ? `<p class="feit">${esc(t.facts)}</p>` : ''}
    ${client ? '' : `<p class="feit">${esc(T.source)}: <code>${esc(t.source)}</code></p>`}
    ${client ? '' : agentLine(t)}
    ${previousBlock(t)}${historyBlock(t)}
    ${standalone ? `<div class="offline-att" data-item="${esc(t.id)}"><button type="button" class="pick">${esc(T.attach)}</button><input type="file" hidden multiple accept="image/png,image/jpeg,image/webp,image/gif,application/pdf"><span class="n"></span></div>` : ''}
  </div>
  <div class="opties">
    ${radios(t)}
  </div>
  <div class="notitie"><label for="n-${esc(t.id)}">${esc(T.note)} <span>${esc(T.optional)}</span></label><textarea id="n-${esc(t.id)}" data-notitie rows="1"></textarea></div>
</article>`;
  const body = `
<style>
.versie { font:12px/18px var(--mono); color:var(--zacht); margin:-4px 0 18px; }
.stappen { margin:6px 0 10px; padding-left:20px; } .stappen li { margin:2px 0; }
.verwacht { border-left:2px solid var(--acc); padding:2px 0 2px 12px; margin:8px 0 10px; }
.agent { font-size:13px; margin:8px 0 0; padding:7px 10px; border:1px solid var(--lijn); background:var(--vlak); }
.agent .st { font-weight:600; margin-right:6px; }
.agent.open .st { color:var(--quote); } .agent.ok .st { color:var(--waar); } .agent.af .st { color:#b3541e; }
.feit { color:var(--zacht); font-size:13px; }
details.geschiedenis, details.eerder { margin:8px 0 0; font-size:13px; }
details.geschiedenis summary, details.eerder summary { cursor:pointer; color:var(--zacht); }
details.geschiedenis ol { margin:6px 0 0; padding-left:20px; } details.geschiedenis li { margin:6px 0; }
details.geschiedenis .wie { display:block; color:var(--zacht); }
details.geschiedenis .noot, .bevinding p { display:block; white-space:pre-wrap; overflow-wrap:anywhere; font-family:var(--mono); font-size:12px; line-height:18px; border-left:2px solid var(--lijn); padding-left:9px; margin-top:3px; }
.bevinding p { font-family:inherit; font-size:14px; line-height:21px; border:0; padding:0; }
details.eerder { border-left:2px solid var(--lijn); padding-left:10px; }
details.dicht { border:1px solid var(--lijn); margin:0 0 10px; background:var(--vlak); }
details.dicht > summary { cursor:pointer; padding:10px 14px; list-style-position:outside; }
details.dicht > summary .eyebrow, details.dicht > summary .titel, details.dicht > summary .reden { display:block; }
details.dicht > summary .titel { font-weight:600; margin:2px 0; } details.dicht > summary .reden { color:var(--zacht); font-size:13px; }
details.dicht > .hoofd { padding:0 14px 12px; }
.bevinding { border:1px solid var(--lijn); padding:10px 14px; margin:0 0 10px; } .bevinding h3 { margin:2px 0 4px; }
.offline-att { margin:8px 0 0; font-size:13px; } .offline-att .pick { font:inherit; padding:5px 10px; border:1px solid var(--lijn); background:var(--bg); color:var(--fg); cursor:pointer; } .offline-att .n { color:var(--zacht); margin-left:8px; }
table.log { border-collapse:collapse; font-size:13px; width:100%; }
table.log td { border-top:1px solid var(--lijn); padding:6px 8px; vertical-align:top; }
table.log td:first-child { font-family:var(--mono); color:var(--zacht); width:17em; white-space:normal; }
table.log td:first-child .at { display:block; }
table.log { table-layout:fixed; } table.log td { overflow-wrap:anywhere; }
@media (max-width:600px) { table.log td:first-child { width:9em; } }
</style>
<div class="thema" role="group" aria-label="${esc(T.view)}">
<button type="button" data-thema="auto" aria-pressed="false" title="${esc(T.system)}" aria-label="${esc(T.system)}"><svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"><path d="M2 3h12v8H2z"/><path d="M6 14h4"/><path d="M8 11v3"/></svg></button>
<button type="button" data-thema="light" aria-pressed="false" title="${esc(T.light)}" aria-label="${esc(T.light)}"><svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"><circle cx="8" cy="8" r="3.2"/><path d="M8 1v1.6M8 13.4V15M15 8h-1.6M2.6 8H1M12.9 3.1l-1.1 1.1M4.2 11.8l-1.1 1.1M12.9 12.9l-1.1-1.1M4.2 4.2L3.1 3.1"/></svg></button>
<button type="button" data-thema="dark" aria-pressed="false" title="${esc(T.dark)}" aria-label="${esc(T.dark)}"><svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round"><path d="M13.4 9.6A5.8 5.8 0 0 1 6.4 2.6a5.9 5.9 0 1 0 7 7z"/></svg></button>
</div>
<h1>${esc(j.title)}</h1>
<p class="versie">${esc(j.id)} · ${esc(j.subject)} · ${esc(T.page)} v${j.version} · ${esc(j.log.at(-1).at.slice(0, 10))}</p>
<p class="lede">${esc(client ? T.ledeClient : T.lede)}</p>
${(client ? j.clientContext : j.context) ? `<div class="let"><b>${esc(T.before)}</b><p>${esc(client ? j.clientContext : j.context)}</p></div>` : ''}
${findingsSection}
${groupedArticles(j.tests || [], article)}

<div class="groep"><h2>${esc(T.answers)}</h2></div>
<table class="uit"><tbody id="uitslag"></tbody></table>
${client ? '' : `<div class="groep"><h2>${esc(T.changes)}</h2></div>
<table class="log"><tbody>
${[...j.log].reverse().map((l) => `<tr><td>v${l.version}<span class="at">${esc(l.at.slice(0, 16).replace('T', ' '))} UTC</span></td><td>${esc(l.text)}</td></tr>`).join('\n')}
</tbody></table>`}
<div class="balkhoes"><div id="balk"></div><div class="knoppen">
<button id="kopieer" type="button">${esc(T.copy)}</button>
<button id="wis" type="button">${esc(T.clear)}</button>
<span class="live" id="live" data-stand="lokaal"></span>
<span id="teller"></span></div></div>
${standalone ? `<p class="feit">${esc(T.downloadHint)}</p><p><button id="download-answers" type="button">${esc(T.download)}</button></p>` : ''}
</main>${standalone ? `<script>${fs.readFileSync(path.join(DP, 'register.js'), 'utf8')}</script><script>${offlineScript(j, T)}</script>` : '<script src="register.js"></script>'}</body></html>
`;
  const target = out || file.replace(/\.json$/, '') + '.html';
  fs.writeFileSync(target, head + '</style></head><body><main>' + body);
  if (!standalone) fs.copyFileSync(path.join(DP, 'register.js'), path.join(path.dirname(file), 'register.js'));
  return target;
}

// The standalone page's own script: attachments stay in memory (a reload drops them, which the
// hint says by being next to the button), and the answers file carries choice, note and the
// attachments as data URLs, read from the same storage key register.js writes.
function offlineScript(j, T) {
  return `(() => {
  const pageId = ${JSON.stringify(j.id)};
  const files = {};
  for (const box of document.querySelectorAll('.offline-att')) {
    const item = box.dataset.item, input = box.querySelector('input'), n = box.querySelector('.n');
    box.querySelector('.pick').addEventListener('click', () => input.click());
    input.addEventListener('change', async () => {
      files[item] = files[item] || [];
      for (const f of input.files) {
        if (f.size > 10 * 1024 * 1024) continue;
        const dataUrl = await new Promise((r) => { const fr = new FileReader(); fr.onload = () => r(fr.result); fr.readAsDataURL(f); });
        files[item].push({ name: f.name, dataUrl });
      }
      n.textContent = (${T.attached.toString()})(files[item].length);
    });
  }
  document.getElementById('download-answers').addEventListener('click', () => {
    let state = {};
    try { state = JSON.parse(localStorage.getItem('dp:' + pageId)) || {}; } catch {}
    const answers = [...document.querySelectorAll('article[data-id]')].map((a) => {
      const s = state[a.dataset.id] || {};
      return { id: a.dataset.id, choice: s.keus || null, note: s.notitie || '', attachments: files[a.dataset.id] || [] };
    });
    const blob = new Blob([JSON.stringify({ pageId, at: new Date().toISOString(), answers }, null, 1)], { type: 'application/json' });
    const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = pageId + '.answers-' + new Date().toISOString().slice(0, 10) + '.json';
    document.body.append(a); a.click(); a.remove();
  });
})();`;
}

const MAGIC = {
  'image/png': ['.png', (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))],
  'image/jpeg': ['.jpg', (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff],
  'image/webp': ['.webp', (b) => b.subarray(0, 4).toString('latin1') === 'RIFF' && b.subarray(8, 12).toString('latin1') === 'WEBP'],
  'image/gif': ['.gif', (b) => b.subarray(0, 4).toString('latin1') === 'GIF8'],
  'application/pdf': ['.pdf', (b) => b.subarray(0, 5).toString('latin1') === '%PDF-'],
};
/** A data URL as checked bytes: only pictures and PDF, and only when the bytes say so. */
function decodeAttachment(a) {
  const m = /^data:([a-z/+.-]+);base64,(.*)$/s.exec(String(a?.dataUrl || ''));
  if (!m || !MAGIC[m[1]]) die(`attachment ${a?.name || '?'}: only PNG, JPEG, WebP, GIF or PDF`);
  const body = Buffer.from(m[2], 'base64');
  if (body.length > 10 * 1024 * 1024) die(`attachment ${a.name}: larger than 10 MB`);
  if (!MAGIC[m[1]][1](body)) die(`attachment ${a.name}: the bytes are not a ${m[1]}`);
  return { body, ext: MAGIC[m[1]][0] };
}

// ---------- commands ----------

// A paper version for a tablet or a printer: one static page, no script, greyscale, a box per verdict and
// ruled lines for the pen. Default size is the reMarkable screen (3:4); `a4` for a printer. The
// client audience leaves out code paths and agent lines, as `export` does.
const SIZES = { remarkable: { width: '157mm', height: '210mm' }, a4: { width: '210mm', height: '297mm' } };
function printHtml(j, { audience = 'client' } = {}) {
  const client = audience === 'client';
  const T = TEXT[j.lang] || TEXT.en;
  const ctxText = client ? (j.clientContext || '') : (j.context || '');
  const box = (label) => `<span class="box"><i></i>${esc(label)}</span>`;
  const agent = (t) => { const a = [...(t.history || [])].reverse().find((h) => h.by === 'agent'); return a ? `<p class="agent">${esc(T.agent)}: ${esc(T.verdict[a.verdict])} · ${esc(a.where)}${a.note ? ` · ${esc(a.note)}` : ''}</p>` : ''; };
  let last = null; const parts = [];
  for (const t of j.tests || []) {
    if (t.group && t.group !== last) parts.push(`<section class="groep"><h2>${esc(t.group)}</h2>${t.groupIntro ? `<p>${esc(t.groupIntro)}</p>` : ''}</section>`);
    last = t.group || last;
    parts.push(`<article>
<p class="eyebrow"><b>${esc(t.id)}</b> · ${esc(t.where)} · ${esc(t.account)}</p>
<h3>${esc(t.title)}</h3>
<ol>${(t.steps || []).map((x) => `<li>${esc(x)}</li>`).join('')}</ol>
<p class="verwacht"><b>${esc(T.expected)}:</b> ${esc(t.expected)}</p>
${t.facts ? `<p class="feit">${esc(t.facts)}</p>` : ''}
${client ? '' : `<p class="feit">${esc(T.source)}: <code>${esc(t.source)}</code></p>${agent(t)}`}
<p class="boxes">${box(T.verdict.ok)} ${box(T.verdict.differs)} ${box(T.verdict['not-tested'])}</p>
<p class="lbl">${esc(T.note)} <span class="photo">${esc(T.photo)} ______</span></p>
<div class="lines"><span></span><span></span><span></span></div>
</article>`);
  }
  const overview = `<section class="groep"><h2>${esc(T.overview)}</h2></section><table class="ov"><tbody>${(j.tests || []).map((t) => `<tr><td class="id">${esc(t.id)}</td><td>${esc(t.title)}</td><td class="b"><i></i></td><td class="b"><i></i></td><td class="b"><i></i></td></tr>`).join('')}</tbody></table>
<p class="feit">${esc(T.verdict.ok)} · ${esc(T.verdict.differs)} · ${esc(T.verdict['not-tested'])}</p>`;
  return `<!doctype html><html lang="${esc(j.lang || 'en')}"><head><meta charset="utf-8"><title>${esc(j.title)}</title>
<style>
* { box-sizing: border-box; } html, body { margin: 0; color: #000; background: #fff; }
body { font: 10.5pt/1.4 Helvetica, Arial, sans-serif; }
h1 { font: 700 20pt/1.15 Georgia, 'Times New Roman', serif; margin: 0 0 6pt; } h2 { font: 700 15pt/1.2 Georgia, serif; margin: 0 0 4pt; } h3 { font: 700 12pt/1.25 Georgia, serif; margin: 2pt 0 4pt; }
.mono { font: 8.5pt/1.4 Menlo, Consolas, monospace; color: #333; }
.cover p { margin: 0 0 6pt; } .cover .ctx { border: 1px solid #000; padding: 7pt 9pt; margin: 8pt 0; font-size: 9.5pt; }
.sign { display: flex; gap: 14pt; margin-top: 12pt; } .sign span { flex: 1; border-bottom: 1px solid #000; padding-bottom: 2pt; }
section.groep { break-before: page; border-bottom: 1.5px solid #000; padding: 0 0 5pt; margin: 0 0 8pt; } section.groep p { margin: 0; font-size: 9.5pt; color: #222; }
article { break-inside: avoid; border: 1px solid #000; padding: 6pt 8pt 7pt; margin: 0 0 7pt; }
.eyebrow { margin: 0; font-size: 8pt; letter-spacing: .03em; text-transform: uppercase; color: #333; }
ol { margin: 0 0 4pt; padding-left: 16pt; } li { margin: 1pt 0; }
.verwacht { border-left: 2px solid #000; padding: 1pt 0 1pt 7pt; margin: 4pt 0; }
.feit { font-size: 8.8pt; color: #333; margin: 3pt 0; } .agent { font-size: 8.8pt; margin: 3pt 0; padding: 3pt 5pt; border: 1px dashed #777; }
code { font: 8pt Menlo, Consolas, monospace; }
.boxes { margin: 6pt 0 2pt; display: flex; gap: 12pt; flex-wrap: wrap; } .box { display: inline-flex; align-items: center; gap: 5pt; font-size: 10pt; } .box i, .ov .b i { display: inline-block; width: 13pt; height: 13pt; border: 1.2px solid #000; }
.lbl { margin: 4pt 0 0; font-size: 8pt; text-transform: uppercase; letter-spacing: .03em; color: #333; display: flex; justify-content: space-between; } .photo { text-transform: none; letter-spacing: 0; }
.lines { display: block; } .lines span { display: block; height: 17pt; border-bottom: 1px solid #999; }
table.ov { width: 100%; border-collapse: collapse; font-size: 9pt; } .ov td { border-bottom: 1px solid #bbb; padding: 3pt 4pt; vertical-align: middle; } .ov .id { font-family: Menlo, monospace; font-size: 8pt; white-space: nowrap; width: 1%; } .ov .b { width: 20pt; text-align: center; }
</style></head><body>
<div class="cover">
<h1>${esc(j.title)}</h1>
<p class="mono">${esc(j.id)} · ${esc(j.subject)} · ${esc(T.page)} v${j.version} · ${esc(j.log.at(-1).at.slice(0, 10))}</p>
<p>${esc(T.pdfLede)}</p>
<p class="feit">${esc(T.legend)}</p>
${ctxText ? `<div class="ctx"><b>${esc(T.before)}</b><br>${esc(ctxText)}</div>` : ''}
<div class="sign"><span>${esc(T.tester)}: </span><span>${esc(T.date)}: </span></div>
</div>
${parts.join('\n')}
${overview}
</body></html>
`;
}
async function pdf(file, { audience = 'client', out, size = 'remarkable' } = {}) {
  const j = load(file);
  const dims = SIZES[size]; if (!dims) die(`unknown --size ${size}; one of ${Object.keys(SIZES).join(', ')}`);
  const htmlPath = (out || file.replace(/\.json$/, '')).replace(/\.pdf$/, '') + '.print.html';
  fs.writeFileSync(htmlPath, printHtml(j, { audience }));
  const require = createRequire(path.join(process.cwd(), 'noop.js'));
  let pw;
  try { pw = await import(path.join(process.env.PLAYWRIGHT_DIR ?? path.dirname(require.resolve('playwright/package.json')), 'index.mjs')); }
  catch (e) { die(`playwright not found (set PLAYWRIGHT_DIR): ${e.message}`); }
  const target = out || file.replace(/\.json$/, '') + (audience === 'client' ? '.tablet.pdf' : '.print.pdf');
  const b = await pw.chromium.launch();
  try {
    const page = await b.newPage();
    await page.goto('file://' + htmlPath); await page.emulateMedia({ media: 'print' });
    await page.pdf({ path: target, width: dims.width, height: dims.height, margin: { top: '9mm', right: '9mm', bottom: '10mm', left: '9mm' }, printBackground: true, preferCSSPageSize: false });
  } finally { await b.close(); }
  fs.unlinkSync(htmlPath);
  return target;
}

const [cmd, ...rest] = process.argv.slice(2);
const { pos, opt } = args(rest);
const file = pos[0] && path.resolve(pos[0]);
if (!cmd || !file) die('usage: uat.mjs <new|render|tick|sync|read|export|import|pdf> <round.json> …', 2);

if (cmd === 'new') {
  if (!PAGE_ID.test(opt.id || '')) die('--id must look like dp-YYYY-MM-DD-slug');
  if (fs.existsSync(file)) die(`${file} exists; a round is never overwritten`);
  const lang = resolveLang(opt.lang);
  const j = { id: opt.id, title: opt.title || opt.id, subject: opt.subject || '', lang, context: opt.context || '',
    version: 1, log: [{ version: 1, at: now(), text: TEXT[lang].first }], tests: [] };
  save(file, j);
  process.stdout.write(file + '\n');
} else if (cmd === 'render') {
  process.stdout.write(render(file) + '\n');
} else if (cmd === 'tick') {
  const j = load(file);
  const id = pos[1];
  const t = (j.tests || []).find((x) => x.id === id);
  if (!t) die(`no test ${id}`);
  if (!['agent', 'owner', 'client'].includes(opt.by)) die('--by must be agent, owner or client');
  if (!VERDICTS.includes(opt.verdict)) die(`--verdict must be one of ${VERDICTS.join(', ')}`);
  // An agent verdict says where it was seen: "checked" without a place is a claim, not a check.
  if (opt.by === 'agent' && !opt.where) die('--where is required for an agent verdict (e2e, local stack at <sha>, …)');
  t.history = t.history || [];
  t.history.push({ by: opt.by, verdict: opt.verdict, where: opt.where || '', note: opt.note || '', at: now(), attachments: opt.attach ? [opt.attach] : [] });
  bump(j, `${id}: ${opt.by} ${opt.verdict}${opt.where ? ` (${opt.where})` : ''}`);
  save(file, j);
  render(file);
  process.stdout.write(`${id} ${opt.by} ${opt.verdict} · v${j.version}\n`);
} else if (cmd === 'close') {
  // Closing keeps the test and its history in the round; it only stops asking.
  const j = load(file);
  const id = pos[1];
  const t = (j.tests || []).find((x) => x.id === id);
  if (!t) die(`no test ${id}`);
  if (!opt.reason) die('--reason is required: say why this question is no longer open');
  t.closed = { at: now(), reason: opt.reason };
  bump(j, `${id}: closed (${opt.reason})`);
  save(file, j);
  render(file);
  process.stdout.write(`${id} closed · v${j.version}\n`);
} else if (cmd === 'sync') {
  const j = load(file);
  const dir = path.dirname(file);
  let answers = { decisions: [] };
  try { answers = JSON.parse(fs.readFileSync(path.join(dir, j.id + '.answers.json'), 'utf8')); } catch {}
  const attDir = path.join(dir, j.id + '.attachments');
  const filesOf = (id) => {
    if (!ITEM.test(id)) return [];
    try { return fs.readdirSync(path.join(attDir, id)).sort().map((n) => `${j.id}.attachments/${id}/${n}`); } catch { return []; }
  };
  const changed = [];
  for (const t of j.tests || []) {
    const d = (answers.decisions || []).find((x) => x.id === t.id) || {};
    const verdict = CHOICE[d.choice] || null;
    const note = (d.note || '').trim();
    const attachments = filesOf(t.id);
    if (!verdict && !note && !attachments.length) continue;
    const last = [...(t.history || [])].reverse().find((h) => h.by === 'owner');
    const same = last && last.verdict === verdict && last.note === note && JSON.stringify(last.attachments || []) === JSON.stringify(attachments);
    if (same) continue;
    t.history = t.history || [];
    t.history.push({ by: 'owner', verdict, where: 'page', note, at: answers.at || now(), attachments });
    changed.push(`${t.id}: owner ${verdict || 'note'}`);
  }
  if (changed.length) { bump(j, changed.join('; ')); save(file, j); render(file); }
  process.stdout.write(changed.length ? changed.join('\n') + '\n' : 'nothing new\n');
} else if (cmd === 'export') {
  if (!opt.out) die('--out <file.html> is required');
  process.stdout.write(render(file, { audience: opt.audience || 'client', standalone: true, out: path.resolve(opt.out) }) + '\n');
} else if (cmd === 'pdf') {
  pdf(file, { audience: opt.audience || 'client', out: opt.out && path.resolve(opt.out), size: opt.size || 'remarkable' }).then((t) => process.stdout.write(t + '\n'));
} else if (cmd === 'import') {
  const j = load(file);
  const by = opt.by || 'client';
  const src = pos[1] && path.resolve(pos[1]);
  if (!src) die('usage: uat.mjs import <round.json> <answers.json> [--by client]');
  const a = load(src);
  if (a.pageId !== j.id) die(`answers are for ${a.pageId}, this round is ${j.id}`);
  // Decode and check every attachment before writing anything: a refused file changes nothing.
  const plan = (a.answers || []).map((ans) => {
    const t = (j.tests || []).find((x) => x.id === ans.id);
    if (!t || !ITEM.test(ans.id)) return null;
    const blobs = (ans.attachments || []).map(decodeAttachment);
    const key = crypto.createHash('sha256').update(JSON.stringify([ans.choice || null, (ans.note || '').trim(), blobs.map((b) => crypto.createHash('sha256').update(b.body).digest('hex'))])).digest('hex');
    return { t, ans, blobs, key };
  }).filter(Boolean);
  const changed = [];
  for (const { t, ans, blobs, key } of plan) {
    const verdict = CHOICE[ans.choice] || null;
    const note = (ans.note || '').trim();
    if (!verdict && !note && !blobs.length) continue;
    const last = [...(t.history || [])].reverse().find((h) => h.by === by);
    if (last && last.importKey === key) continue;
    const dir = path.join(path.dirname(file), `${j.id}.attachments`, t.id);
    const attachments = blobs.map((b) => {
      fs.mkdirSync(dir, { recursive: true });
      const name = `${Date.now()}-${crypto.randomBytes(4).toString('hex')}${b.ext}`;
      fs.writeFileSync(path.join(dir, name), b.body, { flag: 'wx' });
      return `${j.id}.attachments/${t.id}/${name}`;
    });
    t.history = t.history || [];
    t.history.push({ by, verdict, where: 'answers file', note, at: a.at || now(), attachments, importKey: key });
    changed.push(`${t.id}: ${by} ${verdict || 'note'}`);
  }
  if (changed.length) { bump(j, changed.join('; ')); save(file, j); render(file); }
  process.stdout.write(changed.length ? changed.join('\n') + '\n' : 'nothing new\n');
} else if (cmd === 'read') {
  const j = load(file);
  for (const t of j.tests || []) {
    const last = (by) => [...(t.history || [])].reverse().find((h) => h.by === by);
    const side = (by) => {
      const h = last(by);
      if (!h) return by === 'client' ? '' : ` · ${by}: -`;
      return ` · ${by}: ${h.verdict || 'note'}${h.note && by !== 'agent' ? ` "${h.note.replace(/\s+/g, ' ').slice(0, 100)}"` : ''}${h.attachments?.length ? ` (${h.attachments.length} attachment(s))` : ''}`;
    };
    process.stdout.write(`${t.id} ${t.title}${side('agent')}${side('owner')}${side('client')}\n`);
  }
  process.stdout.write(`${j.id} · v${j.version}\n`);
} else die(`unknown command ${cmd}`, 2);

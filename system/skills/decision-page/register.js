// Answers live in localStorage so a half-finished pass survives a reload.
// Shape per decision: { keus: 'o0', notitie: 'free text' } -- either may be absent.
// v1 stored a bare string; read that shape too rather than dropping older answers.
// Language follows the document: <html lang="nl"> gets Dutch, anything else
// English. The page's own text (the decisions) is written in the language of
// the context it belongs to; these are only the controls around it. Add a
// language by adding a key, not by editing the code below.
const TAAL = {
  nl: { teller: (a, n, t) => `${a} van ${n} beantwoord${t ? ` \u00b7 ${t} met alleen een toelichting` : ''}`,
        nietGekozen: 'nog niet gekozen', nietGekozenExport: 'NOG NIET GEKOZEN', alleenNoot: 'alleen toelichting', alleenNootExport: 'ALLEEN TOELICHTING',
        keuze: 'keuze', toelichting: 'toelichting',
        gekopieerd: 'gekopieerd', wisVraag: 'Alle keuzes en toelichtingen wissen?',
        lokaal: 'Opgeslagen in deze browser', live: 'Live: je keuzes komen direct bij de agent',
        opgeslagen: (t) => `Live: opgeslagen voor de agent \u00b7 ${t}`, ontvangen: (t) => `Ontvangen door de agent \u00b7 ${t}`, klaarKnop: 'Verwerk mijn antwoorden', klaarGemeld: (t) => `Klaar gemeld bij de agent \u00b7 ${t}`,
        klaarHint: 'Ik verwerk je keuzes en notities. Nieuwe vragen komen als volgende ronde onder de vraag waar ze uit voortkwamen.',
        stand: (b, o, n) => `${b} besloten \u00b7 ${o} open${n === null ? '' : ` \u00b7 ${n} nieuw in deze ronde`}`,
        ronde: (n) => `Ronde ${n}`, volgtUit: (id) => `volgt uit ${id}`, beslotenIn: (r, l) => `Besloten in ronde ${r}: ${l}`,
        voorspeldGelijk: 'Zoals ik had verwacht.', voorspeldAnders: (l) => `Ik had “${l}” verwacht. Wil je in de toelichting zeggen waarom het dit werd? Daar leer ik het meest van.`,
        wijzig: 'wijzig', inklappen: 'inklappen', exportRonde: 'ronde', exportOuder: 'volgt uit',
        uitNotitie: (p) => `uit jouw notitie bij ${p}`, jeSchreef: (r) => `Je schreef in ronde ${r}:`, betekenis: 'Wat dat betekent:',
        jouwNotitie: (r) => `Jouw notitie (ronde ${r})`, verderIn: '\u2192 verder in', antwoord: 'Antwoord:', exportNoot: (r) => `toelichting (ronde ${r})`,
        fout: 'Niet verstuurd, wel opgeslagen in deze browser', weg: 'Verbinding met de agent weg, opgeslagen in deze browser',
        bijlagen: 'Bijlagen', bijlage: 'Bijlage toevoegen', scherm: 'Schermafbeelding', plak: 'of plak (Cmd+V) of sleep een bestand hierheen',
        filter: ['Alles', 'Open', 'Beantwoord'], filterLabel: 'Toon',
        overigKop: 'Overige punten', overigHint: 'Iets dat bij geen enkele vraag hoort, of nog open staat? Schrijf het hier; het gaat mee met je antwoorden.', overigExport: 'Overige punten',
        weghalen: 'Weghalen', bezig: 'bezig met uploaden', mislukt: (e) => `Niet opgeslagen: ${e}`, alleen: 'Alleen afbeeldingen en PDF, tot 10 MB' },
  en: { teller: (a, n, t) => `${a} of ${n} answered${t ? ` \u00b7 ${t} by a note only` : ''}`,
        nietGekozen: 'not chosen yet', nietGekozenExport: 'NOT CHOSEN YET', alleenNoot: 'note only', alleenNootExport: 'NOTE ONLY',
        keuze: 'choice', toelichting: 'note',
        gekopieerd: 'copied', wisVraag: 'Clear every choice and note?',
        lokaal: 'Saved in this browser', live: 'Live: your choices go straight to the agent',
        opgeslagen: (t) => `Live: saved for the agent \u00b7 ${t}`, ontvangen: (t) => `Received by the agent \u00b7 ${t}`, klaarKnop: 'Process my answers', klaarGemeld: (t) => `Marked done for the agent \u00b7 ${t}`,
        klaarHint: 'I process your choices and notes. New questions come back as the next round, under the question they came from.',
        stand: (b, o, n) => `${b} decided \u00b7 ${o} open${n === null ? '' : ` \u00b7 ${n} new this round`}`,
        ronde: (n) => `Round ${n}`, volgtUit: (id) => `follows from ${id}`, beslotenIn: (r, l) => `Decided in round ${r}: ${l}`,
        voorspeldGelijk: 'As I expected.', voorspeldAnders: (l) => `I expected “${l}”. Would you say why it became this, in the note? That is what I learn most from.`,
        wijzig: 'change', inklappen: 'collapse', exportRonde: 'round', exportOuder: 'follows from',
        uitNotitie: (p) => `from your note on ${p}`, jeSchreef: (r) => `You wrote in round ${r}:`, betekenis: 'What that means:',
        jouwNotitie: (r) => `Your note (round ${r})`, verderIn: '\u2192 continued in', antwoord: 'Answer:', exportNoot: (r) => `note (round ${r})`,
        fout: 'Not sent, saved in this browser', weg: 'Connection to the agent lost, saved in this browser',
        bijlagen: 'Attachments', bijlage: 'Add attachment', scherm: 'Screenshot', plak: 'or paste (Cmd+V) or drop a file here',
        filter: ['All', 'Open', 'Answered'], filterLabel: 'Show',
        overigKop: 'Other open points', overigHint: 'Anything that belongs to no single question, or is still open? Write it here; it travels with your answers.', overigExport: 'Other open points',
        weghalen: 'Remove', bezig: 'uploading', mislukt: (e) => `Not stored: ${e}`, alleen: 'Pictures and PDF only, up to 10 MB' },
};
const T = TAAL[document.documentElement.lang] || TAAL.en;

// One key per page, from its page id, so several register pages can share this file; the
// template's STORE_KEY placeholder is the fallback for a page without an id.
const KEY = document.documentElement.dataset.pageId ? 'dp:' + document.documentElement.dataset.pageId : 'STORE_KEY';           // unique per page; the template's placeholder

function load() {
  let rauw = {};
  try { rauw = JSON.parse(localStorage.getItem(KEY)) || {}; } catch { return {}; }
  const uit = {};
  for (const [id, w] of Object.entries(rauw)) uit[id] = typeof w === 'string' ? { keus: w } : (w || {});
  return uit;
}
let staat = load();
const bewaarLokaal = () => { try { localStorage.setItem(KEY, JSON.stringify(staat)); } catch {} };
const bewaar = () => { bewaarLokaal(); live.push(); };
const vak = (id) => (staat[id] ||= {});
// Another tab of this page saved: take its state, so this tab never writes an older one back.
window.addEventListener('storage', e => { if (e.key === KEY) { staat = load(); ververs(); } });

// Rounds: one page per topic, and a counter-question comes back as a
// follow-up under the question it came from (data-round="2" data-parent="5"), never as a rewrite
// of an answered question or a new page. "Decided" means a choice and no open follow-up; "open"
// means neither choice nor note, or an open follow-up below it; a note on its own answers the
// question, but a follow-up made from that note keeps it open until the follow-up is answered.
// Same block in template.html; keep the two in step.
const rondeVan = (el) => Math.max(1, parseInt(el?.dataset.round, 10) || 1);
function rondes(items) {
  const kids = new Map();
  for (const x of items) if (x.parent) { if (!kids.has(x.parent)) kids.set(x.parent, []); kids.get(x.parent).push(x); }
  const memo = new Map();
  const open = (x, pad = new Set()) => {
    if (memo.has(x.id)) return memo.get(x.id);
    if (pad.has(x.id)) return false;   // a cycle in data-parent: do not loop
    pad.add(x.id);
    const v = !(x.choice || x.note) || (kids.get(x.id) || []).some((k) => open(k, pad));
    memo.set(x.id, v); return v;
  };
  const state = new Map(items.map((x) => [x.id, open(x) ? 'open' : x.choice ? 'besloten' : 'beantwoord']));
  const max = Math.max(1, ...items.map((x) => x.round));
  const tel = (s) => [...state.values()].filter((v) => v === s).length;
  return { state, max, metRondes: items.some((x) => x.round > 1 || x.parent),
    besloten: tel('besloten'), open: tel('open'), nieuw: max > 1 ? items.filter((x) => x.round === max).length : 0 };
}
const uitgeklapt = new Set();   // decided questions the owner opened with "change"; they stay open this visit
const notitieOpen = new Set();  // old notes the owner reopened with "change"
// The note is the entry point of the next round, not a duplicate. The
// first follow-up of a question opens with "Aa · Round 2 · from your note on A", the note quoted
// once ("You wrote in round 1: ...") and, if the agent wrote one, data-meaning ("What that
// means: ..."). The parent then shows one line, "Your note (round 1) -> continued in Aa, Ab", in
// place of its note field; the textarea stays in the DOM, read-only, so the note is still stored
// and exported. A note the agent answered without a follow-up (data-answer on the question) stays
// as a read-only quote with the answer under it: answered, not a new question. "change" reopens
// the old note for editing.
function rondeOpbouw(host, id) {
  if (host._ronde) return host._ronde;
  const r = {}, el = (tag, cls, txt) => { const e = document.createElement(tag); if (cls) e.className = cls; if (txt !== undefined) e.textContent = txt; return e; };
  if (host.dataset.round || host.dataset.parent) {
    r.kop = el('div', 'ronde-kop');
    r.kop.append(el('span', 'ronde-id', id), el('span', 'ronde-tag', T.ronde(rondeVan(host))));
    if (host.dataset.parent) { r.uit = el('span', 'ronde-uit'); r.kop.append(r.uit); }
    r.schreef = el('div', 'ronde-schreef'); r.quote = el('blockquote', 'ronde-noot'); r.schreef.append(r.quote);
    if (host.dataset.meaning) { const m = el('p', 'ronde-betekenis'); m.append(el('b', '', T.betekenis), ' ', host.dataset.meaning); r.schreef.append(m); }
    r.kop.append(r.schreef);
    (host.querySelector(':scope > .hoofd') || host).prepend(r.kop);
    if (!host.id) host.id = `dp-${id}`;
  }
  if (host.dataset.decided !== undefined) {
    r.regel = el('div', 'besloten-regel'); r.tekst = el('span');
    r.knop = el('button'); r.knop.type = 'button';
    r.knop.addEventListener('click', () => { if (uitgeklapt.has(id)) uitgeklapt.delete(id); else uitgeklapt.add(id); ververs(); });
    r.regel.append(r.tekst, r.knop);
    host.prepend(r.regel);
  }
  const vak = host.querySelector('.notitie');
  if (vak) {
    r.vak = vak; r.ta = vak.querySelector('textarea');
    r.nregel = el('div', 'notitie-regel'); r.nregel.hidden = true;
    r.ntekst = el('div', 'notitie-tekst');
    r.nknop = el('button'); r.nknop.type = 'button';
    r.nknop.addEventListener('click', () => { if (notitieOpen.has(id)) notitieOpen.delete(id); else notitieOpen.add(id); ververs(); if (notitieOpen.has(id)) r.ta?.focus(); });
    r.nregel.append(r.ntekst, r.nknop);
    vak.prepend(r.nregel);
  }
  return (host._ronde = r);
}
// ctx: { round, keus, notitie, kinderen: [{id}], ouder: {id, round, notitie} | null, eerste }
function rondeToon(host, id, st, ctx) {
  const r = rondeOpbouw(host, id);
  if (r.kop) {
    // A sibling takes the group's frozen quote, so 5b says "from your note on 5" just like 5a.
    const q = (host.dataset.quote ?? ctx.groepQuote ?? ctx.ouder?.notitie ?? '').trim();
    if (r.uit) r.uit.textContent = q ? T.uitNotitie(ctx.ouder?.id ?? host.dataset.parent) : T.volgtUit(host.dataset.parent);
    // Quoted once, above the first follow-up of the group; its siblings carry only the tag line.
    r.quote.textContent = q;
    r.quote.dataset.label = ctx.ouder ? T.jeSchreef(ctx.ouder.round) : '';
    r.schreef.hidden = !(ctx.eerste && (q || host.dataset.meaning));
  }
  if (r.regel) {
    const besloten = st === 'besloten';
    const dicht = besloten && !uitgeklapt.has(id);
    host.classList.toggle('ingeklapt', dicht);
    r.regel.hidden = !besloten;
    r.tekst.textContent = T.beslotenIn(parseInt(host.dataset.decided, 10) || rondeVan(host), ctx.keus || '');
    r.knop.textContent = dicht ? T.wijzig : T.inklappen;
    r.knop.setAttribute('aria-expanded', String(!dicht));
  }
  if (r.vak) {
    const answer = host.dataset.answer;
    const ingang = !!ctx.notitie && (ctx.kinderen.length > 0 || !!answer);
    if (ingang && r.ta && !r.ta.readOnly && document.activeElement === r.ta) notitieOpen.add(id);   // never fold a note while it is being typed
    const dicht = ingang && !notitieOpen.has(id);
    r.vak.classList.toggle('notitie-dicht', dicht);
    if (r.ta) r.ta.readOnly = dicht;
    r.nregel.hidden = !ingang;
    if (ingang) {
      r.ntekst.replaceChildren();
      if (ctx.kinderen.length) {
        r.ntekst.append(`${T.jouwNotitie(ctx.round)} ${T.verderIn} `);
        ctx.kinderen.forEach((k, i) => { const a = document.createElement('a'); a.href = `#dp-${k.id}`; a.textContent = k.id; r.ntekst.append(...(i ? [', ', a] : [a])); });
      } else {
        const lab = document.createElement('span'); lab.className = 'notitie-label'; lab.textContent = T.jouwNotitie(ctx.round);
        const bq = document.createElement('blockquote'); bq.className = 'notitie-quote'; bq.textContent = ctx.notitie;
        const an = document.createElement('p'); an.className = 'agent-antwoord'; const b = document.createElement('b'); b.textContent = T.antwoord; an.append(b, ' ', answer);
        r.ntekst.append(lab, bq, an);
      }
      r.nknop.textContent = dicht ? T.wijzig : T.inklappen;
      r.nknop.setAttribute('aria-expanded', String(!dicht));
    }
  }
}
function standRegel(s) {
  let el = document.getElementById('rondestand');
  if (!el) {
    el = document.createElement('p'); el.id = 'rondestand'; el.className = 'rondestand'; el.setAttribute('aria-live', 'polite');
    const na = [...document.querySelectorAll('.lede')].pop() || document.querySelector('h1');
    if (na) na.after(el); else document.body.prepend(el);
  }
  el.textContent = T.stand(s.besloten, s.open, s.metRondes ? s.nieuw : null);
}

function groei(ta) { ta.style.height = 'auto'; ta.style.height = `${ta.scrollHeight}px`; }

function ververs() {
  const rijen = [];
  document.querySelectorAll('article[data-id]').forEach(art => {
    const id = art.dataset.id;
    const { keus, notitie } = staat[id] || {};
    const knop = keus ? art.querySelector(`input[value="${CSS.escape(keus)}"]`) : null;
    if (knop) knop.checked = true;
    const ta = art.querySelector('textarea');
    if (ta && ta.value !== (notitie || '')) { ta.value = notitie || ''; groei(ta); }
    art.classList.toggle('af', !!knop);
    // An expectation recorded on the question before it was answered (data-predict) stays
    // hidden until the owner has chosen, so it cannot steer the answer; then it shows as one line.
    if (art.dataset.predict !== undefined && art.dataset.predict !== 'none') {
      let v = art.querySelector(':scope > .voorspelling');
      if (knop) {
        if (!v) { v = document.createElement('p'); v.className = 'voorspelling'; art.querySelector('.opties')?.after(v); }
        const p = art.querySelector(`input[value="${CSS.escape(art.dataset.predict)}"]`);
        v.textContent = knop.value === art.dataset.predict ? T.voorspeldGelijk : T.voorspeldAnders(p?.dataset.kort || art.dataset.predict);
        v.classList.toggle('mis', knop.value !== art.dataset.predict);
      } else if (v) v.remove();
    }
    // Answered: a choice, or a note on its own. A note can be the whole
    // answer ("already done"), or a counter-question the agent turns into a follow-up decision;
    // either way the question is no longer waiting on the owner, so it must not stay "open".
    art.classList.toggle('beantwoord', !!knop || !!(notitie || '').trim());
    art.classList.toggle('heeft-notitie', !!(notitie || '').trim());
    rijen.push({ id, titel: art.dataset.titel, keus: knop ? knop.dataset.kort : null, notitie: (notitie || '').trim(), art,
      round: rondeVan(art), parent: art.dataset.parent || null, choice: !!knop, note: !!(notitie || '').trim() });
  });
  const s = rondes(rijen);
  const perId = new Map(rijen.map(r => [r.id, r]));
  const kinderen = new Map();
  for (const r of rijen) if (r.parent) { if (!kinderen.has(r.parent)) kinderen.set(r.parent, []); kinderen.get(r.parent).push(r); }
  for (const r of rijen) {
    const st = s.state.get(r.id);
    r.art.classList.toggle('open', st === 'open');
    r.art.classList.toggle('besloten', st === 'besloten');
    const o = r.parent ? perId.get(r.parent) : null;
    rondeToon(r.art, r.id, st, { round: r.round, keus: r.keus, notitie: r.notitie, kinderen: kinderen.get(r.id) || [],
      ouder: o ? { id: o.id, round: o.round, notitie: o.notitie } : null, eerste: !r.parent || kinderen.get(r.parent)?.[0] === r,
      groepQuote: r.parent ? kinderen.get(r.parent).map(k => k.art.dataset.quote).find(v => v !== undefined) : undefined });
  }
  standRegel(s);

  const af = rijen.filter(r => r.keus || r.notitie).length;
  const met = rijen.filter(r => !r.keus && r.notitie).length;
  document.getElementById('teller').textContent =
    T.teller(af, rijen.length, met);
  document.getElementById('balk').style.setProperty('--af', `${(af / rijen.length) * 100}%`);
  filter.tel([rijen.length, s.open, rijen.length - s.open]);
  document.getElementById('uitslag').innerHTML = rijen.map(r => {
    const keus = r.keus ? r.keus : `<span class="leeg">${r.notitie ? T.alleenNoot : T.nietGekozen}</span>`;
    const noot = r.notitie ? `<span class="noot">${r.notitie.replace(/[<>&]/g, c => ({'<':'&lt;','>':'&gt;','&':'&amp;'}[c]))}</span>` : '';
    return `<tr><td>${r.id}</td><td>${r.titel}</td><td>${keus}${noot}</td></tr>`;
  }).join('');
}

document.addEventListener('change', e => {
  if (e.target.matches('input[type=radio][name^="b-"]')) {
    vak(e.target.closest('article').dataset.id).keus = e.target.value;
    bewaar(); ververs();
  }
});

document.addEventListener('input', e => {
  if (e.target.matches('textarea[data-notitie]')) {
    vak(e.target.closest('article').dataset.id).notitie = e.target.value;
    groei(e.target); bewaar();
    clearTimeout(e.target._t);
    e.target._t = setTimeout(ververs, 400);   // keep the summary quiet while typing
  }
});

// Filter: all, open or answered. "Open" means neither a choice nor
// a note: a note alone answers too (see ververs). Applied on a click and at load, not on every change,
// so a decision does not vanish from under the cursor the moment it is answered.
const filter = (() => {
  const FKEY = KEY + '-filter', soorten = ['alles', 'open', 'af'];
  const balk = document.createElement('div');
  balk.className = 'filter'; balk.setAttribute('role', 'group'); balk.setAttribute('aria-label', T.filterLabel);
  const knop = soorten.map((s, i) => {
    const b = document.createElement('button'); b.type = 'button'; b.dataset.filter = s;
    b.innerHTML = `${T.filter[i]} <span class="n"></span>`; balk.append(b); return b;
  });
  document.querySelector('.knoppen')?.prepend(balk);
  let stand = 'alles';
  try { stand = localStorage.getItem(FKEY) || 'alles'; } catch {}
  const pas = () => {
    knop.forEach(b => b.setAttribute('aria-pressed', String(b.dataset.filter === stand)));
    document.querySelectorAll('article[data-id]').forEach(art => {
      // "Open" also holds an answered question whose follow-up still waits (see rondes).
      art.hidden = stand === 'open' ? !art.classList.contains('open') : stand === 'af' ? art.classList.contains('open') : false;
    });
    // A group heading without a visible decision below it goes too; the answers table stays.
    let kop = null, zicht = false, telt = false;
    const sluit = () => { if (kop && telt) kop.hidden = !zicht; };
    for (const el of document.querySelectorAll('.groep, article[data-id]')) {
      if (el.matches('.groep')) { sluit(); kop = el; zicht = false; telt = false; }
      else { telt = true; if (!el.hidden) zicht = true; }
    }
    sluit();
  };
  knop.forEach(b => b.addEventListener('click', () => {
    stand = b.dataset.filter; try { localStorage.setItem(FKEY, stand); } catch {}
    pas(); window.scrollTo({ top: 0 });
  }));
  return { pas, tel: (n) => knop.forEach((b, i) => { b.querySelector('.n').textContent = n[i]; }) };
})();

// Examples: a link to a picture inside an option, or in the
// decision's own text, also shows as a thumbnail, so the options can be compared by eye.
// The link stays for full size.
document.querySelectorAll('.optie, article[data-id] > .hoofd').forEach(opt => {
  const links = [...opt.querySelectorAll('a[href]')].filter(a => /\.(png|jpe?g|webp|gif|svg)$/i.test(a.getAttribute('href')));
  if (!links.length) return;
  const rij = document.createElement(opt.matches('.optie') ? 'span' : 'div'); rij.className = 'o-beeld';
  for (const a of links) {
    const v = document.createElement('a'); v.href = a.href; v.target = '_blank'; v.rel = 'noopener';
    v.title = a.textContent;
    const img = document.createElement('img'); img.src = a.href; img.alt = a.textContent; img.loading = 'lazy';
    v.append(img); rij.append(v);
  }
  (opt.querySelector('.o-uit') || opt.lastElementChild).after(rij);
});

// The export text, used by the copy button and sent along in live mode so that
// `serve.mjs --read` prints exactly this.
// The page note: open points that belong to no question, one field per
// page under the last article. Stored beside the answers, sent as pageNote, exported as its own
// section. Same block in template.html; keep the two in step.
const NKEY = KEY + ':note';
const readNote = () => { try { return localStorage.getItem(NKEY) || ''; } catch { return ''; } };
const writeNote = (v) => { try { localStorage.setItem(NKEY, v); } catch {} };
const noteBox = (() => {
  const box = document.createElement('section'); box.className = 'page-note'; box.id = 'page-note';
  const h = document.createElement('h2'); h.textContent = T.overigKop;
  const p = document.createElement('p'); p.id = 'page-note-hint'; p.textContent = T.overigHint;
  const t = document.createElement('textarea'); t.id = 'page-note-text'; t.setAttribute('aria-labelledby', 'page-note-hint'); t.value = readNote();
  t.addEventListener('input', () => { writeNote(t.value); groei(t); live.push(); });
  box.append(h, p, t);
  const arts = document.querySelectorAll('article[data-id]'); const last = arts[arts.length - 1];
  (last ? (last.closest('section') || last) : document.body.lastElementChild).after(box);
  return t;
})();

function exportTekst() {
  const arts = [...document.querySelectorAll('article[data-id]')];
  // A page with rounds says per row which round and which question it follows from, so answers
  // from different rounds stay traceable. A page without rounds exports exactly as before.
  const metRondes = arts.some(a => rondeVan(a) > 1 || a.dataset.parent);
  const regels = arts.map(art => {
    const k = art.querySelector('input:checked');
    const n = (art.querySelector('textarea')?.value || '').trim();
    const rr = metRondes ? `\n    ${T.exportRonde}: ${rondeVan(art)}${art.dataset.parent ? ` \u00b7 ${T.exportOuder}: ${art.dataset.parent}` : ''}` : '';
    let r = `${art.dataset.id}  ${art.dataset.titel}${rr}\n    ${T.keuze}: ${k ? k.dataset.kort : n ? T.alleenNootExport : T.nietGekozenExport}`;
    // On a page with rounds every note says which round it belongs to.
    if (n) r += `\n    ${metRondes ? T.exportNoot(rondeVan(art)) : T.toelichting}: ${n.replace(/\n/g, '\n                 ')}`;
    return r;
  });
  // The page id, title and path head the export, so a pasted answer says which page it answers.
  const kop = `# ${document.title} · ${document.documentElement.dataset.pageId}\npage: ${live.pad || decodeURI(location.pathname)} · ${new Date().toISOString().slice(0, 10)}`;
  const n = readNote().trim();
  return `${kop}\n\n${regels.join('\n\n')}\n${n ? `\n## ${T.overigExport}\n\n${n}\n` : ''}`;
}

document.getElementById('kopieer').addEventListener('click', async () => {
  await navigator.clipboard.writeText(exportTekst());
  const b = document.getElementById('kopieer'), was = b.textContent;
  b.textContent = T.gekopieerd; setTimeout(() => { b.textContent = was; }, 1400);
});

document.getElementById('wis').addEventListener('click', () => {
  if (!confirm(T.wisVraag)) return;
  staat = {}; writeNote(''); noteBox.value = ''; groei(noteBox); bewaar();
  document.querySelectorAll('input[type=radio]').forEach(i => { i.checked = false; });
  document.querySelectorAll('textarea[data-notitie]').forEach(t => { t.value = ''; groei(t); });
  ververs();
});

// Theme switch. "auto" removes the stamp so prefers-color-scheme decides again.
const TKEY = KEY + '-thema';
const knoppen = [...document.querySelectorAll('.thema button')];
function zetThema(keuze) {
  if (keuze === 'auto') document.documentElement.removeAttribute('data-theme');
  else document.documentElement.setAttribute('data-theme', keuze);
  try { localStorage.setItem(TKEY, keuze); } catch {}
  knoppen.forEach(b => b.setAttribute('aria-pressed', String(b.dataset.thema === keuze)));
}
knoppen.forEach(b => b.addEventListener('click', () => zetThema(b.dataset.thema)));
let bewaardThema = 'auto';
try { bewaardThema = localStorage.getItem(TKEY) || 'auto'; } catch {}
zetThema(bewaardThema);

// Live mode (serve.mjs). Opened as file:// nothing below runs and the page works as
// before: localStorage plus the copy button. Served, every change goes to the agent.
// Relative URLs and fetch/SSE only: a ws:// or http:// URL from a page behind an
// HTTPS proxy (tailscale serve) is mixed content and the browser blocks it silently.
// Same block in template.html; keep the two in step.
const live = (() => {
  const el = document.getElementById('live'), pageId = document.documentElement.dataset.pageId || '';
  let klaar = () => {};
  const api = { aan: false, pad: null, push() {}, flush: () => Promise.resolve(), ready: new Promise((r) => { klaar = r; }) };
  const zet = (tekst, stand) => { if (el) { el.textContent = tekst; el.dataset.stand = stand; } };
  const tijd = () => new Date().toLocaleTimeString(document.documentElement.lang || undefined, { hour: '2-digit', minute: '2-digit' });
  zet(T.lokaal, 'lokaal');
  if (location.protocol === 'file:' || !/^dp-\d{4}-\d{2}-\d{2}-[a-z0-9-]+$/.test(pageId)) { klaar(false); return api; }
  // "Process my answers" (same as template.html): the flag rides on the next save; serve.mjs --wait wakes
  // the agent on it. A change after it clears it again.
  // `vuil`: a change this tab has not delivered yet. Only such a change is resent after a
  // reconnect; a tab that merely sat open must not post its old state over a newer one.
  let timer = null, weg = false, afgerond = false, afgerondKnop = null, vuil = false;
  const collect = () => {
    const arts = [...document.querySelectorAll('article[data-id]')];
    const metRondes = arts.some(a => rondeVan(a) > 1 || a.dataset.parent);   // only then round/parent travel along: old pages post what they always posted
    return arts.map(art => {
      const { keus, notitie } = staat[art.dataset.id] || {};
      const knop = keus ? art.querySelector(`input[value="${CSS.escape(keus)}"]`) : null;
      return { id: art.dataset.id, question: art.dataset.titel || '', choice: knop ? keus : null, label: knop ? knop.dataset.kort || null : null, note: (notitie || '').trim(),
        ...(metRondes ? { round: rondeVan(art), parent: art.dataset.parent || null } : {}) };
    });
  };
  const send = async () => {
    clearTimeout(timer); timer = null;
    try {
      const r = await fetch('api/answers', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Decision-Page': '1' },
        body: JSON.stringify({ pageId, title: document.title, kind: 'register', lang: document.documentElement.lang || 'en', decisions: collect(), markdown: exportTekst(), pageNote: readNote(), done: afgerond, at: new Date().toISOString() }) });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      vuil = false;
      zet(afgerond ? T.klaarGemeld(tijd()) : T.opgeslagen(tijd()), 'live');
    } catch { zet(T.fout, 'fout'); }
  };
  api.push = () => { if (!api.aan) return; vuil = true; if (afgerond) { afgerond = false; if (afgerondKnop) afgerondKnop.disabled = false; } clearTimeout(timer); timer = setTimeout(send, 400); };
  api.flush = () => (timer ? send() : Promise.resolve());
  (async () => {
    try {
      const c = new AbortController(); const t = setTimeout(() => c.abort(), 1200);
      const r = await fetch('api/health', { signal: c.signal, cache: 'no-store' }); clearTimeout(t);
      const h = r.ok ? await r.json() : null;
      if (!h || !h.ok) { klaar(false); return; }
      api.aan = true; api.pad = (h.pages || {})[pageId] || null;
    } catch { klaar(false); return; }
    klaar(true);
    zet(T.live, 'live');
    afgerondKnop = document.createElement('button'); afgerondKnop.id = 'done'; afgerondKnop.type = 'button'; afgerondKnop.textContent = T.klaarKnop;
    afgerondKnop.onclick = async () => { afgerond = true; afgerondKnop.disabled = true; await send(); };
    const hint = document.createElement('span'); hint.className = 'klaar-hint'; hint.id = 'done-hint'; hint.textContent = T.klaarHint;
    afgerondKnop.setAttribute('aria-describedby', hint.id);
    document.getElementById('teller')?.before(afgerondKnop);
    afgerondKnop.parentElement?.append(hint);
    // A new port is a new origin with an empty localStorage: take what the server kept.
    try {
      const r = await fetch(`api/answers?page=${encodeURIComponent(pageId)}`, { cache: 'no-store' });
      if (r.ok) {
        let nieuw = false;
        const j = await r.json();
        if (!readNote() && typeof j.pageNote === 'string' && j.pageNote) { writeNote(j.pageNote); noteBox.value = j.pageNote; groei(noteBox); }
        for (const x of j.decisions || []) if (!staat[x.id] && (x.choice || x.note)) { staat[x.id] = { keus: x.choice || undefined, notitie: x.note || '' }; nieuw = true; }
        if (nieuw) { bewaarLokaal(); ververs(); filter.pas(); }
      }
    } catch {}
    const es = new EventSource('api/events');
    es.addEventListener('hello', () => { if (weg) { weg = false; zet(T.live, 'live'); if (vuil) send(); } });
    es.addEventListener('read', e => { if (JSON.parse(e.data).pageId === pageId) zet(T.ontvangen(tijd()), 'ontvangen'); });
    es.addEventListener('reload', e => { const f = JSON.parse(e.data).file || ''; if (!f.endsWith('.html') || decodeURI(location.pathname).endsWith(`/${f}`)) api.flush().finally(() => location.reload()); });
    es.addEventListener('attachments', e => { if (JSON.parse(e.data).pageId === pageId) document.dispatchEvent(new CustomEvent('dp-attachments')); });
    es.onerror = () => { weg = true; zet(T.weg, 'fout'); };
  })();
  return api;
})();

// Attachments: a screenshot or a file per article, live mode only,
// because only serve.mjs can store them. Three ways in: the button (a file picker), paste
// (Cmd+V of a screenshot taken with Cmd+Ctrl+Shift+4, into the article you last touched) or
// drag and drop onto the article; plus "Screenshot", which lets the browser capture one frame
// of a screen or window it asks you to pick. Stored as <page-id>.attachments/<id>/<file>.
// Nothing here runs from file://: the page stays exactly what it was.
live.ready.then((aan) => {
  if (!aan) return;
  const pageId = document.documentElement.dataset.pageId;
  const TYPES = ['image/png', 'image/jpeg', 'image/webp', 'image/gif', 'application/pdf'];
  const stijl = document.createElement('style');
  stijl.textContent = `.bijlagen{margin:10px 0 0;padding:10px 12px;border:1px dashed var(--lijn);font-size:13px}
.bijlagen.sleep{border-color:var(--acc);background:var(--gekozen)}
.bijlagen .rij{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.bijlagen button{font:inherit;padding:5px 10px;border:1px solid var(--lijn);background:var(--bg);color:var(--fg);cursor:pointer}
.bijlagen button:focus-visible{outline:2px solid var(--acc);outline-offset:2px}
.bijlagen .hint{color:var(--zacht)} .bijlagen .melding{color:var(--quote);margin-top:6px}
.bijlagen ul{list-style:none;margin:8px 0 0;padding:0;display:flex;flex-wrap:wrap;gap:8px}
.bijlagen li{position:relative;border:1px solid var(--lijn);background:var(--bg)}
.bijlagen li a{display:block} .bijlagen li img{display:block;width:132px;height:88px;object-fit:cover}
.bijlagen li .pdf{display:flex;align-items:center;justify-content:center;width:132px;height:88px;color:var(--zacht);font-family:var(--mono)}
.bijlagen li .weg{position:absolute;top:3px;right:3px;padding:0 6px;line-height:20px;font-size:14px}`;
  document.head.append(stijl);
  let laatste = null;
  const blokken = new Map();
  const lijstVan = async () => { try { const r = await fetch(`api/attachments?page=${encodeURIComponent(pageId)}`, { cache: 'no-store' }); return r.ok ? (await r.json()).files || [] : []; } catch { return []; } };
  const toon = async () => {
    const files = await lijstVan();
    for (const [id, b] of blokken) {
      const ul = b.querySelector('ul');
      ul.replaceChildren(...files.filter((f) => f.item === id).map((f) => {
        const li = document.createElement('li');
        const a = document.createElement('a'); a.href = f.url; a.target = '_blank'; a.rel = 'noopener'; a.title = f.name;
        if (f.type === 'application/pdf') { const s = document.createElement('span'); s.className = 'pdf'; s.textContent = 'PDF'; a.append(s); }
        else { const img = document.createElement('img'); img.src = f.url; img.alt = f.name; img.loading = 'lazy'; a.append(img); }
        const weg = document.createElement('button'); weg.type = 'button'; weg.className = 'weg'; weg.textContent = '×'; weg.title = T.weghalen; weg.setAttribute('aria-label', `${T.weghalen} ${f.name}`);
        weg.addEventListener('click', async () => {
          await fetch(`api/attachments?page=${encodeURIComponent(pageId)}&item=${encodeURIComponent(id)}&name=${encodeURIComponent(f.name)}`, { method: 'DELETE', headers: { 'X-Decision-Page': '1' } });
          toon();
        });
        li.append(a, weg); return li;
      }));
    }
  };
  const stuur = async (id, bestand) => {
    const b = blokken.get(id); const m = b.querySelector('.melding');
    if (!TYPES.includes(bestand.type) || bestand.size > 10 * 1024 * 1024) { m.textContent = T.alleen; return; }
    m.textContent = T.bezig;
    try {
      const r = await fetch(`api/attachments?page=${encodeURIComponent(pageId)}&item=${encodeURIComponent(id)}`, { method: 'POST', headers: { 'Content-Type': bestand.type, 'X-Decision-Page': '1' }, body: bestand });
      if (!r.ok) throw new Error((await r.json().catch(() => ({}))).error || `HTTP ${r.status}`);
      m.textContent = '';
    } catch (e) { m.textContent = T.mislukt(e.message); }
    toon();
  };
  const schermfoto = async (id) => {
    let stroom;
    try {
      stroom = await navigator.mediaDevices.getDisplayMedia({ video: true, audio: false });
      const v = document.createElement('video'); v.srcObject = stroom; v.muted = true; await v.play();
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const c = document.createElement('canvas'); c.width = v.videoWidth; c.height = v.videoHeight;
      c.getContext('2d').drawImage(v, 0, 0);
      const blob = await new Promise((r) => c.toBlob(r, 'image/png'));
      if (blob) await stuur(id, blob);
    } catch { /* cancelled, or the browser has no screen capture: nothing to store */ }
    finally { stroom?.getTracks().forEach((t) => t.stop()); }
  };
  for (const art of document.querySelectorAll('article[data-id]')) {
    const id = art.dataset.id;
    const b = document.createElement('div'); b.className = 'bijlagen';
    const rij = document.createElement('div'); rij.className = 'rij';
    const kop = document.createElement('b'); kop.textContent = T.bijlagen;
    const input = document.createElement('input'); input.type = 'file'; input.multiple = true; input.accept = TYPES.join(','); input.hidden = true;
    input.addEventListener('change', () => { for (const f of input.files) stuur(id, f); input.value = ''; });
    const kies = document.createElement('button'); kies.type = 'button'; kies.textContent = T.bijlage; kies.addEventListener('click', () => { laatste = id; input.click(); });
    rij.append(kop, kies);
    if (navigator.mediaDevices?.getDisplayMedia) { const sc = document.createElement('button'); sc.type = 'button'; sc.textContent = T.scherm; sc.addEventListener('click', () => { laatste = id; schermfoto(id); }); rij.append(sc); }
    const hint = document.createElement('span'); hint.className = 'hint'; hint.textContent = T.plak; rij.append(hint, input);
    const melding = document.createElement('div'); melding.className = 'melding'; melding.setAttribute('role', 'status');
    b.append(rij, melding, document.createElement('ul'));
    (art.querySelector('.notitie') || art).after(b);
    if (!art.querySelector('.notitie')) art.append(b);
    blokken.set(id, b);
    art.addEventListener('focusin', () => { laatste = id; });
    art.addEventListener('pointerdown', () => { laatste = id; });
    b.addEventListener('dragover', (e) => { e.preventDefault(); b.classList.add('sleep'); });
    b.addEventListener('dragleave', () => b.classList.remove('sleep'));
    b.addEventListener('drop', (e) => { e.preventDefault(); b.classList.remove('sleep'); for (const f of e.dataTransfer.files) stuur(id, f); });
  }
  // Paste goes to the article last touched; text pasted into a field stays text.
  document.addEventListener('paste', (e) => {
    const files = [...(e.clipboardData?.files || [])].filter((f) => TYPES.includes(f.type));
    if (!files.length || !laatste) return;
    e.preventDefault();
    for (const f of files) stuur(laatste, f);
  });
  document.addEventListener('dp-attachments', toon);
  toon();
});

ververs(); filter.pas();

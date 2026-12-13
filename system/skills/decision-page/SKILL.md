---
name: decision-page
description: Turn open product or design decisions into one local HTML page the owner can decide on - per decision the current state (A), the advised proposal (B), the alternatives considered (C, D), wireframe mockups, pros and cons, a comparison table, what was rejected and why, evidence links, radio choices persisted in the browser and a "copy decisions as markdown" button that brings the answers back into the chat, or, in live mode (serve.mjs), every click written straight to an answers file the agent reads. Triggers - "show me the options", "what were the other options", "make a decision page", "I want to see what I am choosing", "put this on the page too", an open question with 2+ viable directions after a walkthrough or review.
related:
  - page-charts
---

# decision-page: options the owner can see, compare and answer

A decision the owner cannot see is a decision that stalls. This skill turns a
set of open decisions into one self-contained HTML file: every decision shows
what exists now, what you advise, what else you considered and what you
rejected, each with a wireframe, pros and cons, and evidence. The owner clicks
their choices; the page hands the answers back as markdown.

The skill exists because one-line questions in chat ("A or B?") get vague
answers, while a page with mockups next to each other gets decisions in one
pass, and the record of *why* survives the conversation.

## When to use

- After a walkthrough, review or audit produced findings that need an owner
  decision with two or more viable directions.
- When the owner asks "what were the other options?" or "what am I choosing?".
- When a decision has consequences the owner should see (a flow, a screen, a
  role), not just read.

Do **not** use it for a single yes/no, for decisions you can make yourself
under the project's conventions, or as a substitute for building the recipe.

## Hard rules

- **Local file, never published.** Write under the project's docs (for example
  `R&D/decisions/<date>-<topic>-decisions.html` when the repo has an `R&D/` folder, otherwise `docs/ux/<date>-<topic>-decisions.html`), open it with the OS opener, and
  never publish it to a hosted artifact: decision pages carry confidential
  product and client context.
- **Evidence over claims.** Every "now (A)" links to a real screenshot or
  measurement from the walkthrough; a claim without evidence is marked as such.
- **Every argument says where it comes from.** Each claim that carries an
  advice (a number, a cost, a "nobody asked for it", a "users will miss it")
  gets a provenance label right after it: `<span class="prov measured">`
  (measured or checked in this session: DOM, code, git, backlog),
  `<span class="prov calculated">` (derived from measured numbers; say from
  which), or `<span class="prov estimated">` (a guess, a reading off a
  screenshot, or a general design rule not tested in this product). The lede
  explains the three labels once. Measure before you estimate: a size or a
  height comes from the running page (`getBoundingClientRect`, through shadow
  roots), not from a screenshot: a size read off a screenshot reads as fact
  and is often wrong. `check.mjs` fails an option page whose advice card
  carries no label.
- **Advice is one option, visibly.** Exactly one option per decision is
  outlined as the advice; the others are equal cards, not straw men.
- **Rejected options are listed with the reason.** One line each, under the
  comparison table, so the owner does not ask "did you consider X?".
- **The page speaks the owner's language and the product's canonical terms**
  (roles, object names) from the glossary or spec; never invent names on the
  page that the product does not use.
- **Every page carries a page id, and every answer says what it answers.**
  `<html data-page-id="dp-YYYY-MM-DD-slug">`, shown under the title in small
  monospace, and each decision has a short id (`1`, `3b`). The copied export
  starts with the page id, the page title and the file path, and every row
  repeats the decision id and its full question, so an answer pasted into a
  chat hours later still says which page and which question it belongs to,
  also when the owner has two pages open. `check.mjs` fails a page without a
  page id.
- **Ask what needs the owner, their judgment first.** Ask
  only what needs the owner: taste, a trade-off, a deviation from a source. A
  question an authority already answers (a norm, research, a platform guideline) is
  not asked one by one: its default follows from the source and the page offers one
  question to accept all defaults, with room to override single ones. Order the
  questions so the owner's judgment comes first. There is no maximum: as many
  questions as the decision needs; when there are many, organise them (groups, the
  judgment questions on top) rather than cut them. Why: on a long page the owner
  answers in page order and stops somewhere; sourced answers tend to match the advice
  anyway, taste answers are where the owner's own view lives.
- **Choices persist and travel back.** Radio per decision, optional remark,
  stored in `localStorage`, exported as a markdown table the owner pastes into
  the chat, or, in live mode, sent to `serve.mjs` as they click and read back
  with `--read`. Record the answers in the spec or decision log afterwards.

## Steps

1. **Collect the decisions.** From the findings (walkthrough table, review),
   list each decision as one sentence with the question mark at the end. Group
   sub-questions under the decision they belong to (a "3b" row rather than a
   new decision).
2. **Per decision, enumerate the option space** before writing: A = now, B =
   your advice, C and D = the other directions you weighed. If you only have A
   and B, you have not weighed enough; if you have five, merge or reject.
3. **Write each option as a card**: tag (Now / Proposal, advice / Option C),
   heading in one line, a wireframe in the page's mock idiom (rows, steppers,
   buttons, checks, a nav column), a plus-list and a min-list, and for "now"
   the evidence links (screenshots with step numbers).
4. **Add the comparison table**: one row per option, columns that matter for
   this decision (actions for the user, where a future feature lands, build
   size, risk). Highlight the advised row.
5. **Add the "also considered, rejected" line** with the reason.
6. **Add the choice block**: one radio per option plus a free text remark,
   `data-decision` set to the decision title so the markdown export is
   readable.
7. **Cross-decision dependencies**: when decisions interlock (a flow decision
   that changes where a later feature lands), add a short "coherence" note or
   a small table: what this decision needs from that one, and vice versa.
8. **Render-check before presenting**: open the file in a headless browser
   (see `check.mjs`), count the radios per decision, assert no horizontal
   scroll and no clipped card text, and look at a screenshot yourself.
9. **Present in one message**: the file path, the list of decisions with your
   advice in one line each, and how to answer. In live mode: the URL from the
   start line, and "click; your choices reach me directly, no copying needed".
   Static: click, copy markdown, paste.
10. **When the answers come back**: in live mode run `node serve.mjs --read
    <page.html>` when the owner says they are done (or whenever you check);
    it prints the same markdown the copy button would, and the page then shows
    "received by the agent". Better: start `--wait` in the background when you present the page;
    the owner's "Process my answers" click then hands you the answers. Static: the owner pastes the export. Either way,
    record the answers in the spec or decision log with the date and the page
    id, one section per round (see "Rounds" below), then act. Update the page's
    title to mark it decided, and stop the server (`--stop`) once the decisions
    are recorded.
11. **Counter-questions become a round on the same page**, not a rewrite and
    not a new page. See "Rounds" below; it is the default.

## Rounds: one page per topic, follow-ups under the question they came from

Why: the owner often picks one of the options or fills in the note and then
presses "Process my answers", but that does not answer every question, and it
raises new ones. A note is often a counter-question. Answering it by
rewriting the answered decision loses what the owner said; answering it on a new
page scatters one topic over several files. So: **one page per topic, and every
pass of the owner is a round on it.**

**Numbering.** A follow-up from decision `5` is `5a`, `5b`; a follow-up from `5a`
is `5a1`. Place it directly under its parent in the page. Never renumber or
reword an answered decision: the owner's answer belongs to the question as it
was asked.

**Markup.** On the follow-up (a register `<article>`, or an option page
`<section class="decision">`):

| attribute | on | meaning |
|---|---|---|
| `data-round="2"` | follow-up | the round it was asked in |
| `data-parent="5"` | follow-up | the id it follows from (register: `data-id`; option page: the radio `name`, e.g. `d5`) |
| `data-quote="..."` | follow-up | the owner's note it answers, frozen as written; without it the page quotes the parent's current note |
| `data-meaning="..."` | first follow-up | optional: one line on what you understood the note to mean |
| `data-decided="1"` | parent | once decided: fold it to one line, "Besloten in ronde 1: <choice>" |
| `data-answer="..."` | question | you answered its note without a follow-up |

Both templates carry a commented example after their first decision.

**The note is the entry point of the next round, not a duplicate.** The first
follow-up of a group opens with "5a · Ronde 2 · uit jouw notitie bij 5", the
note quoted once ("Je schreef in ronde 1: ...") and the `data-meaning` line;
its siblings carry only the tag line. Each follow-up has its own note field.
The parent no longer shows its note field but one line, "Jouw notitie (ronde 1)
→ verder in 5a, 5b", with links. The field stays in the DOM, read-only, so the
note is still stored and exported; "wijzig" reopens it for editing. A note
you answered without a follow-up (`data-answer`) stays as a read-only quote
with your answer under it: answered, not a new question. The page never folds
a note while the owner is typing it.

**Status line**, at the top, computed live: "N besloten · N open · N nieuw in
deze ronde" (without rounds: "N besloten · N open").

- **besloten** (decided): a choice, and no open follow-up below it.
- **open**: neither a choice nor a note, or an open follow-up below it.
- A note without a choice answers the question (the register's rule), but a
  follow-up made from that note keeps the parent open until it is answered;
  then the parent counts as answered, not as decided.
- **nieuw in deze ronde**: the questions in the highest round on the page.

The register's "Open" filter uses the same definition.

**Fold.** Set `data-decided="N"` on a question once it is decided in round N.
It folds to "Besloten in ronde N: <choice>" with a "wijzig" toggle that opens it
again, still editable; the summary follows a changed choice. Fold decided
questions from earlier rounds so the new round is what the owner sees first.

**Export.** On a page with rounds every row says its round and parent: the
register export adds `ronde: 2 · volgt uit: 5` under the title and labels the
note `toelichting (ronde 2)`; the option page's table gets the columns `ronde`
and `volgt uit`. The answers file carries `round` and `parent` per row. A page
without rounds exports and posts exactly what it did before (a golden test
holds that), and `serve.mjs` accepts both shapes.

**Recording.** Write the answers into the spec or decision log with one section
per round: `## Ronde 2 (2026-11-08)` with the rows of that round and the round-1
notes they answer. The page id stays the same across rounds.

**When a separate, linked page is right instead.** Only when a topic truly
splits off: the follow-up needs its own option space (A/B/C/D cards and a
compare table) about a different subject, or it has a different audience or
deadline. Then make a new page with its own page id, and on the parent add a
`data-answer` saying where it went, with the link.

## Live mode: answers without copy-paste

The page alone is a file: the owner clicks, copies the markdown, pastes it into
the chat. That round trip is the step that gets skipped. Live mode serves the
page from `serve.mjs` on `127.0.0.1`; every choice and note is posted as the
owner makes it (debounced), lands next to the page as
`<page-id>.answers.jsonl` (every save) and `<page-id>.answers.json` (latest),
and the agent reads it with `--read`. Everything else stays: the page id, the
cards, the table, the rejected options, the evidence, the copy button.

**When**: the owner is reachable now and you expect to iterate (decide, adjust
the page, decide again). For a page the owner will open tomorrow, or on a
machine where nothing can run, plain `file://` is the right shape: the page
detects that and behaves exactly as before.

**Start** (it must outlive the shell that started it; `--detach` gives it its
own session, writes a pid file next to the page and prints one JSON line):

```bash
node system/skills/decision-page/serve.mjs R\&D/decisions/2026-10-15-topic-decisions.html --detach
# {"pid":..,"port":..,"url":"http://127.0.0.1:PORT/2026-10-15-topic-decisions.html",
#  "answers":".../dp-2026-10-15-topic.answers.jsonl","pages":[..],"pidFile":"..","root":".."}
```

Without `--detach`, run it as the agent's background task or under `nohup`.
`--port N` pins a port; otherwise a free one is picked. Pass a folder instead
of a file to serve several pages. Starting again on the same folder reuses the
running server and prints its line with `"reused":true`.

**Read** (prints the export markdown; exit 3 means no answers yet):

```bash
node system/skills/decision-page/serve.mjs --read R\&D/decisions/2026-10-15-topic-decisions.html
node system/skills/decision-page/serve.mjs --read dp-2026-10-15-topic --dir R\&D/decisions
```

**Wait for "Process my answers"** (the owner says it on the page, not in the terminal): a live page
shows a "Verwerk mijn antwoorden" / "Process my answers" button next to the counter, with a hint line under it: "Ik verwerk je keuzes en
notities. Nieuwe vragen komen als volgende ronde onder de vraag waar ze uit voortkwamen." The
label says what happens next: the agent processes, and new questions come back as a round. It saves the choices with `done: true`; a change
after it clears the flag again. Run this as a background task right after presenting the page:

```bash
node system/skills/decision-page/serve.mjs --wait R\&D/decisions/2026-10-15-topic-decisions.html
```

It returns on a done the agent has not read yet (an earlier round's done does not count again),
prints exactly what `--read` prints and drops the same read marker, so the click wakes the agent
with the answers in hand. No need to ask the owner to type "klaar".

**Stop**: `node system/skills/decision-page/serve.mjs --stop R\&D/decisions`
(the folder or the page; it is idempotent).

**What the owner sees**: a status in the toolbar. "Live: your choices go
straight to the agent" (green dot), "saved for the agent" after each save,
"received by the agent" once you ran `--read`, and "Saved in this browser"
(grey) when opened as a file or when the server is gone. Editing the page on
disk reloads it in the browser; choices survive because they also sit in
`localStorage` and on the server. A new port is a new origin with empty
storage, so on load the page takes the server's last answers.

**Attachments (register page)**: in live mode every article of a register page gets an
"Attachments" block: a file picker, a "Screenshot" button (the browser captures one frame of a
screen or window you pick), paste (Cmd+V of a screenshot taken with Cmd+Ctrl+Shift+4, into the
article last touched) and drag and drop. Pictures (PNG, JPEG, WebP, GIF) and PDF only, up to
10 MB, the type checked against the bytes. They land next to the page as
`<page-id>.attachments/<article-id>/<time>-<random>.<ext>` and `--read` lists them with their
paths, also before any choice was made, so the agent can open them. A test round (expected
result per step, who checked, evidence) is a natural user: the owner ticks and attaches proof,
the agent reads it back. Opened as a file, the page shows no attachment block.

**On a phone or another machine**: `tailscale serve --bg --https=<port>
http://127.0.0.1:<server port>` keeps the page inside the tailnet. Never
`tailscale funnel`: that publishes a confidential page to the internet. Turn it
off afterwards with `tailscale serve --https=<port> off`.

**Security**: the server binds loopback only and refuses anything else; serves
nothing outside its folder (no `..`, no symlink escapes, no dotfiles); accepts
answers only with a JSON content type and an `X-Decision-Page` header (a
cross-site page cannot send that without a preflight this server never
grants); refuses a Host header that is not loopback or `*.ts.net` (DNS
rebinding; add one with `--allow-host`); caps the body at 64 KB; and writes
only whitelisted fields. No request headers are stored, so a proxy's identity
headers (tailscale adds the user's login) never reach the answers file. The
answers are the owner's words: nothing secret belongs in a decision note, and
the files sit next to the page, so ignore or commit them as you would the page.

## Two shapes: the option page and the register page

The skill has two templates. Pick by *how many decisions* and *how much each one
needs*, not by taste.

**`template.html`, the option page.** Two to five decisions that each deserve
the full treatment: A/B/C/D cards, a wireframe per option, a comparison table,
what was rejected. Use it when the owner must *see* the consequence of a choice.

**`template-register.html` plus `register.js`, the register page.** Ten to twenty
decisions carried over from a gaplog, review or audit, where each is small but
none may be lost. Full option cards times sixteen is unreadable; here each
decision is one block: the problem, where it lives, the provenance of the
evidence, two or three options, and a note field. Grouped by theme, with a
running counter and a copy-out at the bottom.

What the register page adds beyond the option page:

- **Provenance per decision.** Every entry says `Measured today` (green) or
  `Quoted` (amber) with the date of the original measurement. This is the part
  that lets an owner stand behind a choice: a finding from three weeks ago that
  nobody re-ran is not the same as one you just watched fail. Never mark
  something measured that you did not run in this session.
- **A correction block** at the top for when an earlier decision page carried a
  premise that has since been disproved. An owner who decides on a claim you
  have already retracted has made a decision you will have to undo. State the
  wrong claim, the right number, and how you got it.
- **A multi-line note per decision, not a one-line remark.** The option page's
  single-line field gets single-line answers. A textarea that grows gets the
  actual reason, the "yes but", and the counter-question, which is often more
  valuable than the radio itself. A note without a choice is kept, counts as
  answered and is counted separately: "I want to know what this costs first" is an answer.
- **A three-state theme switch** (system / light / dark), which is a house
  requirement for anything with a UI, not a nicety. Both templates carry it,
  stamped on `<html data-theme>` by an
  early inline script so a dark page does not flash light, stored under
  `dp:<page-id>-thema`. `check.mjs` fails a page without it.
- **A page note for everything else**: under the last
  question, "Overige punten" / "Other open points", one free text field for what
  belongs to no single question or is still open. It travels with the answers
  as `pageNote`, `--read` prints it as its own section, and a fresh browser gets
  it back from the server. Read it as carefully as a note on a question: an
  open point there becomes a new question (a next round) or work, never
  nothing. Both templates carry it; `check.mjs` fails a page without it.
- **A filter: all, open, answered**, with a count on each. "Open" means neither a
  choice nor a note. A note on its own answers the question: it is either the whole
  answer or a counter-question, and a counter-question becomes a follow-up the
  agent adds to the page as the next round (see "Rounds"); the old question then
  stays open only as long as that follow-up is. The export marks
  such a row `NOTE ONLY`; read the note and act on it. It applies on a click, not on every
  change, so an answered decision does not vanish from under the cursor. Group headings
  with nothing visible below them hide too.
  The option page has a filter too: "All", "To answer",
  "Answered" ("Alle", "Te beantwoorden", "Beantwoord"). "To answer" is narrower than
  the register's "Open": only a question with neither a choice nor a note of its own.
  A parent that is open only because a follow-up below it is open is not shown there,
  so the owner sees exactly the questions that still wait for an answer. Also on a
  click only; the counts follow every change. The status line keeps its own
  definition of open.
- **Charts in a decision.** When an option rests on numbers or a structure, draw it with the
  **page-charts** skill (`chart.mjs`): a `grid` of options x requirements or a `scatter`
  with quadrants, `highlight` on the advised option. Its SVG reads this page's `--accent`,
  `--ink`, `--muted` and `--line`, so it follows the theme and dark mode.
- **Examples by eye.** A link to a picture (`.png`, `.jpg`, `.webp`, `.gif`, `.svg`)
  inside an option or in the decision's own text also shows as a thumbnail, so the
  owner compares options by looking, not by opening tabs. Link a real screenshot per
  option wherever the choice is visible on a screen.

## Theme: the client's, otherwise the house style

A decision page is the owner's document but it speaks about a product. So:

1. **The client has a brand**: use their tokens and faces. The page sits next
   to their product; matching it is what makes the mockups legible as *their*
   screens.
2. **No client brand, or an internal page**: fall back to the agentBrain house
   style, flat, thin borders, lime accent, Sentient for headings, Instrument
   Sans for text, Spline Sans Mono for code. Never Inter, Roboto, Poppins or
   Lato as a display face; the slop test fails on them.

   There are **two** house palettes and they are not interchangeable. agentBrain
   is lime `#bef264` on near-black `#17171a`, as in its own onboarding mocks and
   landing animations. Frontmatters flat is orange `#dd4b12` / `#ff6a2c`. A page
   about agentBrain takes lime; a Frontmatters page takes orange. Lime is the
   identity but fails as text on a light ground, so the light theme darkens it
   to `#4d6b16` and keeps the real lime on the dark ground where the brand
   actually lives.

Swap only the token block and the font link at the top of the template. The rest
of the sheet reads through the tokens, so a rebrand is one edit, not a sweep.

## Language follows the context, from one attribute

A decision page is read by one person in one language, and which language that is
depends on the context it belongs to: a Dutch client's page is Dutch, an
international project's page is English, an internal agentBrain page follows the
framework's own convention.

Set it in one place: `<html lang="nl">` or `<html lang="en">`. The controls
around the decisions (the counter, "not chosen yet", the copy confirmation, the
reset question, the labels in the exported text, the live status) come from the
`TAAL` dictionary at the top of `register.js` (and in `template.html`'s script)
and follow that attribute. Add a language by adding a
key to that object; never by editing the code that reads it.

The decisions themselves are authored in that same language: they are your
writing, not interface chrome, so there is no second copy to keep in sync. That
also means the page has no language switch, and should not get one. A switch
would promise a translation of the content that nobody wrote.

The trap this avoids: a counter, export labels or a confirm dialog hardcoded in
one language inside the script would render English decisions under a Dutch
counter, and nothing would warn about it.

## Traps that cost a rebuild

- **An unescaped quote in `data-titel` truncates the attribute** and the summary
  row silently goes blank. Escape the attribute, then check the summary table
  has as many filled rows as there are decisions.
- **A styling rule on a bare element inside a block hits every instance.** A
  `.let b { display:block; text-transform:uppercase }` meant for the label also
  caught a `<b>` used for emphasis mid-sentence and threw a heading into the
  middle of a paragraph. Scope to the direct child.
- **The stored shape will change.** Going from `{id: 'o1'}` to
  `{id: {keus, notitie}}` drops every earlier answer unless the reader accepts
  both. Read the old shape; do not migrate silently and do not lose the owner's
  work.
- **A theme defined only inside a media query** leaves the page painting one
  theme's text on the other's ground the moment someone toggles. Light on bare
  `:root`, dark twice: behind the preference and behind the stamp.

- **`ws://` from a page behind HTTPS is blocked, silently.** A live page reached
  through `tailscale serve` is an HTTPS origin; a hard-coded `ws://` or
  `http://` URL from it is mixed content and the browser drops it without a
  visible error, so the page looks live and nothing arrives. (The Superpowers
  brainstorm companion fails exactly here.) The live code therefore uses
  relative URLs only (`api/health`, `api/answers`, `api/events`) over fetch and
  Server-Sent Events, never WebSocket, and the server answers `api/*` under any
  path prefix. Keep it that way when you edit the script.

- **A compare table wider than the phone hides its last column.** Four or more
  columns do not fit 390px, and `overflow-x: auto` on a wrapper scrolls inside the
  table, so the check reports no horizontal page scroll while a column is simply
  out of view. The template stacks rows below 600px and labels each cell from the
  header row (`data-label`); keep the header as the first row so the labels fill.
  Look at the 390px screenshot of the table, not only at the check's numbers.

## Extending a page later

Counter-questions from the owner's notes are a round, not an extension: see
"Rounds" above.

When the owner asks for more (another decision, the tenant-configurable
candidates, a "now in the app" measurement, a recipe screenshot instead of a
hand-drawn mock), add a numbered section in the same file and commit; keep the
`data-decision` titles stable so stored choices survive, or accept that they
reset and say so.

Prefer a real recipe screenshot from Storybook over a hand-drawn mock as soon
as the recipe exists: the mock is for the decision, the recipe is the truth.

## Files

- `template-register.html` + `register.js`: the register page (many small
  decisions): provenance markers, grouped blocks, multi-line notes, three-state
  theme switch, counter and copy-out. Replace the placeholders in caps.
- `template.html`: the page skeleton: styles for option cards, mock idiom,
  comparison table, choice blocks, sticky toolbar, and the script for
  persistence, markdown export and live mode. Copy it and replace the
  placeholder section; the controls follow `<html lang>` through the `TAAL`
  dictionary in its script (`nl`, `en`).
- `check.mjs`: headless render check: radios per decision, horizontal
  scroll, clipped text, the three-state theme switch, the page note, and the done button in
  live mode (it serves the page for a moment, or reuses the running server;
  `--no-live` skips that), screenshot. A page built from an old template fails
  on the last two. Needs Playwright resolvable from the current directory or
  `PLAYWRIGHT_DIR`.
- `serve.mjs`: live mode (start, `--read`, `--stop`, `--detach`), no
  dependencies. The live client code sits in `template.html` and `register.js`
  as the same block; keep the two in step.
- `test.sh`: `test/serve.test.mjs` (server and CLI, `node --test`) and
  `test/live.render.mjs` (browser round trip; `--shots <dir>` for toolbar
  screenshots, `--proxy-port 8445` to repeat it behind `tailscale serve`).

## Related

- Walkthrough findings feed this page; the page's answers feed the spec.
- For explaining a concept rather than deciding one, use `brain-explain`.
- For a deep, evidence-checked treatment of one option, use `deep-dive`.
- For a list of statements a counterpart confirms or corrects (not options), use `review-list`.

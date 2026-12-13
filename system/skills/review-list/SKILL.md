---
name: review-list
description: Turn a markdown checklist of statements into one tickable review page a counterpart (a client, a colleague) works through on their own - per item Klopt / Klopt niet / Weet ik niet (or Yes / No / Unsure, or your own labels), a note where needed, a counter, a filter, and a hand-back block that copies the answers as text or downloads them as .md and .json; nothing leaves the browser. Self-contained HTML that works from file://, or --embed for a site's own layout; theme-agnostic through a dozen --rl-* variables. read.mjs takes the mailed answers back in and writes an answered copy of the checklist. Triggers - "maak hier een vinkbare lijst van", "laat de klant dit bevestigen", "kan de klant dit afvinken", "lijst om te laten controleren", "review list", "tickable checklist with notes", "let the client confirm or correct this", "confirm these claims".
experimental:
  since: 2026-11-19
  uses: [first-use-2026-11-19]
  promote_when: second use on a different subject (another client or an internal list)
---

# review-list: a checklist the counterpart confirms or corrects

Some lists are not decisions and not tests: they are statements someone else must confirm.
"The website says you are open on Saturdays." "The team has four bakers." The author cannot
check them; the counterpart can, line by line, and their "no, it is the 3rd" is the valuable
part. In a mail thread those answers come back as "all fine except the phone number", and the
other eighty lines are never looked at.

This skill turns the checklist into one page where every line gets a verdict and, where needed, a
note, and where the counterpart hands the whole set back in one go. The markdown stays the only
source; the page is built from it and thrown away.

The page is theme-agnostic: it carries the mechanics, the host supplies the look.

## When to Use

- A list of statements (claims on a website, facts in a proposal, assumptions in a plan) that a
  counterpart must confirm or correct before it goes out.
- The counterpart works on their own time, without the agent or a server: the page is a file
  they open, or a section of a site they already visit.
- More than a handful of lines: below five, ask in the mail.

**Not this skill:**

- Options the owner chooses between, with mockups, pros and cons: `decision-page`.
- A test round with steps, an expected result and who saw what where: `uat`.
- review-list is for a list of statements a counterpart confirms or corrects. Its verdicts are
  "right / wrong / don't know", never "A / B / C".

## Hard rules

- **Local or embedded, never published to a hosted artifact.** The page carries client content.
  Hand it over as a file (mail, chat, a shared drive the counterpart already uses) or embed it in
  the client's own site. Never a public URL that the counterpart did not choose.
- **Every page carries a page id**, `rl-YYYY-MM-DD-slug`, on `<html data-page-id>` and under the
  title. `build.mjs` refuses any other shape; `check.mjs` fails a page without it.
- **The export says which page and which item each answer belongs to.** The markdown starts with
  the title, the page id and the file name; every line ends with the item id in backticks. The
  JSON carries the page id, the verdict labels and every item with its text. An answer pasted
  into a chat a week later still says what it answers.
- **Nothing leaves the browser.** Answers sit in `localStorage` under `rl:<page-id>`; a download
  is a Blob URL; nothing is fetched or posted. The page says so to the counterpart.
- **No third-party requests.** The standalone page ships a Content-Security-Policy that allows
  only its own inline style and script (by hash) and `data:` images, nothing else; no fonts, no
  CDN, no analytics. `check.mjs` and the browser test fail on any request that leaves the file.
- **The markdown stays the single source.** Edit the checklist, rebuild the page; never edit the
  page. An edited item gets a new id (its old answer no longer applies), which is the point.

## Procedure

1. **Write or collect the checklist** as markdown (fixtures in `test/fixtures/` show the shape):

   ```markdown
   # What the website says about you: please confirm or correct

   One or two intro paragraphs: why this list, how to answer.

   ## Every page
   - [ ] Address: 1 Example Road, Sometown. In the footer and on the contact page.
   - [ ] We reply "within one working day". Do you manage that?

   ### Contact form
   - [ ] A first meeting is free. (proposal, please confirm)
   ```

   `# ` is the title, `## ` and `### ` are groups, `- [ ] ` is an item; an indented line
   continues the item; plain `- ` lists and paragraphs are shown as text. A leading frontmatter
   block is skipped. One statement per item, with where it appears, so the counterpart can find
   it. An item that ends in `?`, contains "in te vullen", or carries a parenthesised
   "voorstel" / "proposal" marker opens its note field at once (`--ask-note <regex>` replaces
   that rule).

2. **Build the page** in the counterpart's language:

   ```bash
   node system/skills/review-list/build.mjs checklist.md --out review.html \
     --lang nl --id rl-2026-11-19-website-claims --send-to info@example.org
   ```

   `--lang nl|en` (else `$AGENTBRAIN_LOCALE`; with neither it refuses: ask, never guess).
   `--verdicts "Ja,Nee,Weet ik niet"` relabels (two or three; stored by position, so relabelling
   keeps answers). `--send-to` takes an address (becomes a mailto line) or a whole sentence.
   `--title` overrides the `# ` title. Without `--id` the id is today plus the file name.

3. **Check it** (step 5 of Verification), then hand the file over with one line on what to do:
   "open it, answer per line, press Download, mail both files back".

4. **For a site**, build with `--embed` instead (see "Embedding" below) and let the site include
   the three files.

5. **Take the answers in.** The counterpart mails the `.json` (and the `.md`), or pastes the text.

   ```bash
   node system/skills/review-list/read.mjs rl-2026-11-19-website-claims.answers-2026-11-21.json
   node system/skills/review-list/read.mjs <answers.json> --apply checklist.md
   ```

   The first prints the same markdown the page exported. `--apply` writes
   `checklist.answered.md` next to the checklist: `[x]` for the first verdict, `[!]` for the
   second, `[?]` for the third, the note as indented `> ` lines, open items left `[ ]`. It never
   writes the checklist itself. Ids the checklist no longer has (an item edited since the page was
   built) are listed on stderr; their answers are still in the printed markdown.

6. **Act on every "no" and every note.** A correction goes into the source the statement came
   from (the site, the proposal), then into the checklist; an "unsure" becomes a question back.
   A note without a verdict counts as open: the counterpart has not ticked it yet.

## Embedding

```bash
node system/skills/review-list/build.mjs checklist.md --out site/claims --embed --lang nl --id rl-2026-11-19-claims
# site/claims.fragment.html  site/claims.js  site/claims.css
```

Include `claims.css` in the head, `claims.js` with `defer` once, and the fragment where the list
belongs. The fragment holds the list and a `<script type="application/json" data-rl-config>` (data,
never executed); `claims.js` is a classic script with no inline code, no handlers in the markup and
no `eval`, so it runs under `script-src 'self'` (the browser test proves that with a strict CSP).
The standalone page is the one place with inline script, allowed by hash in its own CSP. Embedded,
there is no theme switch: the host owns light and dark. Map the host's tokens once; the README
shows how.

## Theming

Every colour, face and radius goes through a `--rl-*` custom property with a sober fallback
(system font stack, neutral greys, an ink-blue accent), documented at the top of `review.css`:
`--rl-bg`, `--rl-surface`, `--rl-text`, `--rl-muted`, `--rl-line`, `--rl-accent`,
`--rl-on-accent`, `--rl-focus`, `--rl-font`, `--rl-font-heading`, `--rl-radius`, `--rl-measure`.
Light and dark follow `prefers-color-scheme`, overridden by `data-theme="light|dark"` on `<html>`.
The standalone page carries the three-state switch (system, light, dark) of the register page,
stored under `rl:<page-id>-theme` and stamped before the first paint. A host that sets a variable
owns it in both themes: map it to a token that already switches.

## Pitfalls

- **Editing an item resets its answer.** The id is a hash of the heading path and the text. Fix
  typos before you send the page, not after; after, `read.mjs --apply` lists the orphans.
- **A "no" without a note.** The page opens the note on "no" and "unsure" and the hint asks for
  one, but it cannot force it. Ask back; do not guess what was meant.
- **A note alone is not an answer here.** Unlike decision-page (where a note answers a question),
  a statement waits for a tick; the export says "open" with the note under it.
- **Language by accident.** The chrome (counter, filter, hand-back) follows `--lang`, the items
  are your text. A Dutch list under English chrome reads as careless; set `--lang`.
- **The answers live in one browser.** A counterpart who switches device starts empty. Say "answer
  on one device, then download". Clearing site data clears the answers; the download is the
  record.
- **The clipboard is refused on `file://` in some browsers.** The page then shows the text
  selected in a textarea; the download always works.
- **The privacy scan reads "sk-" plus ten or more name characters as an API key.** That is why
  the flag is the short `--ask-note`: a longer hyphenated name after "ask-" is refused at commit.

## Verification

1. `bash system/skills/review-list/test.sh` (or `node --test system/skills/review-list/test/`):
   parser, ids, ask-note rule, export, answers file round trip, apply, build and read commands,
   and with Puppeteer the browser round trip (build, open from `file://`, answer two, reload,
   filter, copy and its fallback, download, read back, clear, keyboard, theme, JS off, no
   horizontal scroll, `--embed` under a strict CSP).
2. Puppeteer: `PUPPETEER_MODULE=/path/to/node_modules/puppeteer`. Without it the browser tests
   are skipped and test.sh says so; that is not a pass.
3. `RL_SHOTS=<dir>` writes screenshots at 1280 and 390, light and dark, with items answered.
4. `node system/skills/review-list/check.mjs review.html [--out <dir>]` on every page you hand
   over: page id, one pill per verdict per item, note fields, the theme switch, no horizontal
   scroll at 390 and 1280 in both themes, no console error (a CSP refusal shows there), no
   request outside the file. Exit 77 means skipped (no Puppeteer), never pass.
5. Look at the screenshots yourself, phone and desktop, light and dark, before you send.

## Skill patterns

From `system/skill-patterns.md`: not focus-based (one scope) and not one subcommand CLI; it is a
tool skill with three scripts (build, read, check), like decision-page and uat. The **optional
private skill extension** applies: owner defaults (a usual `--send-to`, a house palette to map)
go in `vault/skills/review-list.private.md`, never in this folder.

## Shared code with decision-page (not done yet)

`review.js` and decision-page's `register.js` solve the same small problems separately: the
three-state theme switch, answers in `localStorage` per page id, a growing note, a counter with an
all / open / answered filter, copy with a fallback. A shared browser module (and a shared
`check.mjs` core) would serve both. It was left out of this skill on purpose: refactoring
decision-page is its own change, with its own tests.

## Files

- `build.mjs` - checklist to page (standalone or `--embed`).
- `read.mjs` - answers file to markdown; `--apply` writes `<name>.answered.md`.
- `check.mjs` - headless render check (Puppeteer).
- `review.js` - the browser module; `review.css` - the look and the variables.
- `lib/checklist.mjs` - parser, ids, ask-note rule, apply, inline markdown (Node).
- `lib/export.mjs`, `lib/text.mjs` - export and the nl / en texts (pure; bundled into the page).
- `test/` - unit, CLI and browser tests; `test/fixtures/` a Dutch and an English checklist.

## References

- `system/skills/decision-page/` - the page id, the theme switch, the export that names page and
  question, "nothing is published".
- `system/skills/uat/` - `export` for a client as a self-contained file and `import` of the
  answers file it hands back; review-list's download and `read.mjs` follow that shape.

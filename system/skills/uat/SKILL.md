---
name: uat
description: User acceptance testing (UAT) the owner and the agent both tick off - per test where, with which account, the steps, what to expect and where in the code that comes from, rendered from one JSON file into a versioned local page; the owner ticks, notes and attaches screenshots or files on the page (live via decision-page's serve.mjs), the agent ticks with a place it was seen, and every change bumps the page version. Triggers - "UAT", "what should I see", "test list", "testlijst", "acceptance test", "can you check it and I check it too", "tick it off once validated", a release on a test stack the owner wants to verify.
---

# uat: user acceptance testing the owner and the agent both tick off

A release is not checked when the agent says so, nor when the owner clicked around. It is
checked when both looked at the same written expectation, each from their own side, and the
record says who saw what, where. This skill makes that record: one JSON file per UAT round, a page
rendered from it, verdicts from both sides with their place and evidence.

The owner wants to be told what they should see, based on facts and the code, not
assumptions; then they check, then the agent checks, each with check marks, screenshots and
file uploads, in a list that can be reused.

## When to Use

- A release sits on a test stack and the owner will look at it before production.
- The owner asks what they should see, or wants to tick things off.
- After a fix round, to record that each finding is really gone.

Not for choosing between options (that is `decision-page`), not for a runbook of operational
steps with gates (`runbook`), not for a backlog (a task tracker).

## Procedure

1. **Facts first, from the code and the data.** For every test: the exact screen, button and
   text from the source (i18n catalogue, component), the host and account from the runbook and
   the database (read-only), and the data that decides what is visible (an empty table, a
   filter row that hides itself). A test whose expectation you did not trace to a file is a
   guess; write the source in the test (`source`).
2. **Create the round.**
   ```bash
   node system/skills/uat/uat.mjs new <dir>/<date>-<slug>.json \
     --id dp-YYYY-MM-DD-<slug> --title "UAT release …" --subject "release … · <sha>" [--lang en|nl]
   ```
   **Language.** The page speaks the readers' language: `--lang`, else `$AGENTBRAIN_LOCALE`,
   else `defaultLocale` in agentBrain's `brain.json`. When none is set the command refuses:
   ask the owner which language the readers speak, never guess. Code, file names and the
   skill itself stay English; only the page text follows the language (`TEXT` in `uat.mjs`;
   add a language there).
   Then fill `tests` in the JSON: `id`, `title`, `where`, `account`, `steps[]`, `expected`,
   `facts` (what the data makes visible or not), `source`, `history: []`, and optionally
   `group` (a persona or screen; consecutive tests with the same group share one heading, with
   `groupIntro` as its one-line lead). Put hosts and
   accounts in `context`. Client data stays in the client's sealed folder.
3. **Render and serve it.**
   ```bash
   node system/skills/uat/uat.mjs render <round.json>
   node system/skills/decision-page/serve.mjs <round.html> --detach
   ```
   The owner ticks a verdict per test (seen as expected / differs / not tested), writes a
   note and attaches screenshots or files (button, paste, drag, screen capture). It all
   reaches the folder at once.
4. **Check it yourself and tick with the place.**
   ```bash
   node system/skills/uat/uat.mjs tick <round.json> T3 --by agent --verdict ok \
     --where "e2e, 6ba0a6ec" --note "list 7 -> 6, no 'Untitled item'"
   ```
   `--where` is required: the test stack itself, or a local stack at the same commit when the
   check needs a sign-in you must not do (never the owner's passkeys or credentials on a
   non-local host). Say which in the note.
5. **Take the owner's answers in.** `uat.mjs sync <round.json>` moves the owner's verdicts,
   notes and attachments into the history and bumps the version; `read` prints one line per
   test. Look at every attachment (`serve.mjs --read` lists their paths).
6. **Act on what differs.** A "differs" or a note with a question becomes a finding, a fix
   with a test, or a decision page. Tick again after the fix; the history keeps both.

## When a round moves on: findings, closed tests, changed questions

Once answers come in, keep only the question that is still open and keep the rest readable:

- **Findings** (`findings: [{id, status, title, text}]` in the round): what the round found, each
  with a status ("decision needed", "fixed in the next build"), shown above the tests.
- **Close** a test that needs no more answer: `uat.mjs close <round.json> <id> --reason "<why>"`.
  It stays in the round and on the page, folded, with its steps, the agent line and every answer;
  it is no `<article>`, so the counter, the filter and the export only see open questions.
- **Change** a question by moving its old wording into `previous: [{at, until, title, steps,
  expected, why}]` and writing the new one. `until` is the time of the change: a verdict from
  before it stays in the history but no longer shows as the check of the new wording.

## A file for the client (no server, no agent)

```bash
node system/skills/uat/uat.mjs export <round.json> --out <for-client.html> [--audience client]
node system/skills/uat/uat.mjs import <round.json> <answers.json> [--by client]
```

`export` writes one self-contained page: no code paths, no agent notes, no change log, the
client lede, and `clientContext` (not the owner's `context`) in "Before you start". It works
opened as a file: the client ticks, notes and attaches screenshots or PDFs, then presses
"Download answers", which saves one JSON file with everything, attachments included. The
owner sends the page and gets that file back by mail or chat; `import` checks the page id and
every attachment (type checked against the bytes, max 10 MB, all refused when one is wrong),
writes the attachments next to the round and adds the verdicts to the history as `client`.
Importing the same file twice changes nothing. A reload of the client's page drops
attachments not yet downloaded; the choices and notes stay (localStorage).

## A paper version for a tablet or a printer

```bash
PLAYWRIGHT_DIR=… node system/skills/uat/uat.mjs pdf <round.json> [--audience client|owner] [--size remarkable|a4] [--out <file.pdf>]
```

One static PDF, greyscale, a box per verdict and ruled lines for the pen, a photo-number field per
test (labelled in the round's language, `Photo no.` in English) and an overview table at the end to tally. The default size is the reMarkable screen (3:4);
`a4` for a printer. The client audience (default) leaves out code paths and agent lines and uses
`clientContext`, like `export`. The answers come back on paper or as photos: type them into the
round with `tick --by client`, never guess from memory.

## Pitfalls

- **"Checked" without a place.** The agent's tick refuses an empty `--where`. A check on a
  local stack is not a check on the test stack: say so.
- **Expectations from memory.** The owner's question was exactly this. Trace each claim to a
  file or a query, and note what the data hides (a control that only appears for some records
  stays invisible when the test stack has none of them).
- **A test that needs data the stack does not have.** Say it in `facts` and give the step that
  creates it (delete a case first, then look).
- **Editing the HTML by hand.** The JSON is the truth; a hand edit is gone on the next render.
- **Internal context in a client file.** `export` leaves out `context`; write what the client
  needs in `clientContext`.
- **Client data in the page.** Use the test tenant's made-up data; keep the round in the
  client's sealed folder, never published.

## Verification

- `node --test system/skills/uat/test/uat.test.mjs`: new, render (escaping, page
  id, version), tick (version bump, refusals), sync (once, with attachments), read.
- Open the rendered page at 1280 and 390, light and dark: every test, the agent line, the
  verdict radios and the attachments block in live mode.

## References

- `system/skills/decision-page/` - `serve.mjs` (live answers, attachments), `register.js`,
  `template-register.html` (the page's look, read at render time).
- `system/skills/runbook/` and a backlog tracker - the neighbours this skill is not.
- Related: `system/skills/review-list/` - a list of statements a counterpart confirms or corrects, not a test round.

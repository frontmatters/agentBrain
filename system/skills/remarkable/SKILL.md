---
name: remarkable
description: >
  Manage a reMarkable tablet's library through rmapi from macOS, Linux or Windows: set it
  up, upload a PDF, make writable page templates (lined, grid, dots, Cornell, meeting, day
  planner), and reorganise folders (move, rename, tidy the root) in one paced, logged batch that is
  checked against the current tree first and never deletes without the owner's yes. Use
  for "put this on my reMarkable", "organise my reMarkable", "ruim mijn reMarkable op",
  "zet dit op mijn reMarkable", "rename my reMarkable folders", "make a reMarkable
  template", "maak een template voor mijn reMarkable", or any bulk change to the tablet's
  library. Not for making the PDF itself (uat prints at the reMarkable size).
argument-hint: setup | upload <pdf> [folder] | template <name>|all | organise
user-invocable: true
resources:
  - scripts/rm-batch.sh
  - scripts/rm-setup.sh
  - scripts/rm-template.mjs
experimental:
  since: 2026-12-06
  uses: []
---

# reMarkable

The tablet's library lives in the reMarkable cloud; [rmapi](https://github.com/ddvk/rmapi)
reads and changes it from any computer: macOS, Linux (also a server or a Raspberry Pi) and
Windows. Everything here runs on all three; the scripts need bash and node. This skill is the safe way to use it: read the tree,
plan, get the owner's yes, run the plan in one paced session, verify.

## When to use

- A PDF or document should land on the tablet.
- The owner wants a page to write on: lined, grid, dots, Cornell notes, a meeting sheet,
  a day planner.
- The owner wants the library tidied: loose files into folders, folders renamed, a new
  structure.
- Before any change of more than a few items: always through `scripts/rm-batch.sh`.

## Setup (once)

1. Install rmapi from the official release:
   ```bash
   scripts/rm-setup.sh install            # to ~/.local/bin; --dir=DIR, --tag=vX.Y.Z
   ```
   It picks the build for this machine (`scripts/rm-setup.sh asset` prints which: macOS
   arm64/intel, Linux amd64/arm64, Windows x64/arm64 under Git Bash), downloads it from
   GitHub and installs it only when its sha256 equals the digest GitHub publishes for that
   file. No digest, or a mismatch: nothing is installed.
2. Linking the account is the **owner's** step (a login): they run `! rmapi` and enter the
   one-time code from my.remarkable.com. Each machine links once and keeps its own token;
   never read or copy it. On a server without a screen that works the same way.
3. Check: `rmapi ls /` lists the library.

## Upload a PDF

```bash
rmapi mkdir "/folder"            # fails harmlessly when it exists
rmapi put --force file.pdf "/folder"
```

The document is named after the file without `.pdf`, so give the file the title the
owner should see. `--force` replaces an earlier upload of the same name **and its
annotations**; for a new document leave it out.

## Templates: pages to write on

A native reMarkable template sits in the tablet's system folder: it needs SSH (developer
mode on the Paper Pro) and every firmware update wipes it. These templates are PDFs
instead: they go through the cloud like any document, survive updates and sync to every
device. On the tablet, duplicate the document for each new use and write on the copy.
They do not appear in the tablet's own "new notebook" template list.

```bash
node scripts/rm-template.mjs list                       # the templates and what is on them
node scripts/rm-template.mjs make all --out=<dir>       # one PDF per template
node scripts/rm-template.mjs make grid --spacing=4 --pages=30 --size=rm2 --out=<dir>
```

| Template | On the page |
|---|---|
| `lined` | ruled lines (7 mm) with a margin line |
| `grid` | square grid (5 mm), centred |
| `dots` | dot grid (5 mm), centred |
| `cornell` | title and date, cue column, notes, summary box |
| `meeting` | subject, date, present; notes; action items with a who column |
| `day` | date; 07:00 to 21:00 with half hours; priorities, to do, notes |

- `--size`: `pro` (Paper Pro, default), `rm2` (reMarkable 2), `a4` (a printer). The same
  page works on the other 3:4 tablet, scaled.
- `--pages`: default 10. Adding a page on the tablet gives a blank page, not a copy of
  the template, so make as many as a notebook needs.
- `--spacing`: the ruling in mm for `lined`, `grid`, `dots`, `cornell` and `meeting`.
- `--lang`: the labels. Without it: `$AGENTBRAIN_LOCALE`, then agentBrain's
  `defaultLocale`; none set, the script refuses and you ask the owner.
- The file name is the title the tablet shows (`Ruitjes 5 mm`, `Vergadering`).

The PDF is written directly: grey vector lines and the PDF base font, no browser, no
fonts to install. Put them on the tablet with a batch, in a folder of their own:

```
mkdir "/Templates"
put "/path/to/Ruitjes 5 mm.pdf" "/Templates"
```

`rm-batch.sh check` and `run` as below. A new template is a function in `DRAW` plus its
labels in `TEXT` and a line in `TEMPLATES`; look at the result as a picture before it goes
to the tablet (`pdftoppm -png -r 110 -f 1 -l 1 file.pdf out`).

## Organise the library

1. **Read the tree:** `scripts/rm-batch.sh tree > tree.txt` (every folder `[d]` and
   document `[f]` with its full path).
2. **Plan with the owner.** Show what is loose, what looks duplicated, what you propose.
   Ask about names you cannot judge: handwritten notebooks are not readable, so do not
   guess what "Notebook 14" is about. Wait for the yes.
3. **Write the commands file**, one command per line, every argument in double quotes:
   ```
   mkdir "/Projects"
   mv "/Notebook 12" "/notebooks"          # into an existing folder
   mv "/Music" "/music"                    # rename: target does not exist yet
   ```
   Renaming nested folders: deepest first, so a parent keeps its old name while its
   children are renamed.
4. **Check:** `scripts/rm-batch.sh check plan.txt`. It refuses unquoted lines, `rm`, a
   source that is not in the tree, and a rename that clashes on case.
5. **Run:** `scripts/rm-batch.sh run plan.txt --log=<scratchpad>/rm-batch.log`. One rmapi
   session, 5 seconds between commands, file count compared before and after.
6. **Verify and report** from a fresh tree, with the log path so every move can be undone.

## Rules

- **Never delete without the owner's explicit yes**, also not duplicates: one copy may
  hold their annotations. `rm` needs `--allow-rm` and is for empty folders or items the
  owner named.
- Moving and renaming keep annotations; `put --force` replaces them.
- Keep a log of every change, so it can be undone.

## Pitfalls

| What happens | Why | Do this |
|---|---|---|
| `429` after a dozen changes | every `rmapi` call logs in and loads the tree; the cloud rate-limits bursts, per change as well as per login | one session with pauses: `rm-batch.sh run` |
| `cannot rename multiple nodes` | rmapi matches names case-insensitively; a folder `JavaScript notes` next to a notebook `javascript notes` cannot be told apart | `check` refuses it; rename one of them on the tablet |
| a folder cannot be found | its name contains `/` (`Selfhelp / Management`): rmapi reads it as a path | rename it on the tablet |
| `no matches` on the second of two same-named items | one `mv` moved both | check the tree, do not retry blindly |
| names with `’`, `|` or `:` | fine when quoted | always quote, copy names from the tree |

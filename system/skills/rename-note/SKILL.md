---
name: rename-note
description: Rename a vault note safely - move it, re-derive its id and rewrite every wiki-link to it in the vault and its sealed spaces, proved by counting links before and after, or change nothing at all. Also normalises note names to lowercase kebab-case. Use when a note gets a new name or folder, when links went dead because of a rename, or to normalise names ("rename this note", "hernoem deze note", "normaliseer de namen"). Not for folders, project index notes or code symbols (refactor-brain, rename-symbol).
argument-hint: "<old> <new> [--dry-run] [--commit] | --normalize [<dir>] [--apply]"
user-invocable: true
related:
  - refactor-brain
  - rename-symbol
resources:
  - bin/rename-note
  - test.sh
---

# rename-note

A note rename looks like `mv` plus find-and-replace. It is three changes that must
land together: the file moves, its `id` changes (the id is a UUID5 of the path),
and every `[[link]]` to it follows. Miss one and the vault has a dead link or an id
the commit hook refuses. Do it by hand and the links you miss are the ones written
differently: another case, a non-breaking hyphen, an anchor, a label, a path.

`rename-note` does all three and then proves it, or puts everything back.

## Usage

```bash
R="$AGENTBRAIN_DIR/system/skills/rename-note/bin/rename-note"   # ~/agentBrain when unset
"$R" learnings/Old-Name "new name" --dry-run    # the plan: target, links, files
"$R" learnings/Old-Name "new name" --commit     # do it, commit per repository
"$R" learnings/x projects/y/x                   # move to another folder
"$R" --normalize                                # list names that are not kebab-case
"$R" --normalize learnings --apply --commit     # rename those, one checked rename each
```

`<old>` and `<new>` are vault-relative; a leading `vault/` and `.md` are optional.
A bare `<new>` stays in the same folder.

## Normalised names

Two spellings name the same note when they differ only in case, in the kind of dash
(U+2010 to U+2015, U+2212 and friends all count as `-`), in Unicode composition
(NFC), in a `.md` suffix or in a table escape (`\|`). The tool matches links that
way, so `[[Old‑Name|label]]` with non-breaking hyphens is found, and it refuses a
new name that is the same note name as an existing one elsewhere: a link to it
would become ambiguous.

A new name becomes lowercase kebab-case ASCII (`"New Name"` -> `new-name`).
A dot stays (`x.wargame`, `v1.2`). `--keep-name` uses the name exactly as given.
`--normalize` leaves convention names alone (`README`, `SKILL`, `CHANGELOG`, a
leading `_`, an ISO timestamp), and skips `index.md` notes and folders that are
generated, archived, evidence or code (`archive/`, `legacy/`, `extracted/`,
`reviews/`, `bewijs/`, `memories/`, `sessions/`, `addons/`, `skills/`, ...).

## What it checks

Refused before anything moves:

- the target exists, or its name is taken by another note (in any folder, the
  public checkout included);
- the old name is shared by two notes: a link cannot say which one it means;
- old and new are in different repositories. A sealed space is its own repository,
  and moving a note across that boundary is not a rename;
- the note is an `index.md` (named by its folder; move the folder);
- the new path is absolute, contains `.` or `..`, or lies outside the vault;
- with `--commit`: a file it would change has uncommitted edits of its own. A
  commit takes whole files, so those edits would ride along under the rename's
  message. Commit or set them aside, or rename without `--commit`.

Proved after the change, or everything is restored (Ctrl-C and SIGTERM
included): every byte, line endings too, the file at its old path and its git
index entry as it was, staged edits included:

- links resolving to the new name == links that resolved to the old name before;
- no link still resolves to the old name;
- the total number of links is unchanged;
- no new dead link;
- the id matches the new path.

Links resolve the way `scripts/checks/check-vault-content.sh` resolves them, and
links in inline code and fenced blocks are left as written. A link is matched
within one line, as the checker does. Only the `id` inside the frontmatter is
replaced. A folder typed in another case (`Learnings/`) resolves to the folder
on disk. `.trash/` and `quarantine/` are not edited, so a link there to the old
name stays as it was.

It reports, and does not rewrite, mentions of the old path outside wiki-links:
a path in prose or a Markdown link in the vault, and a path in an agent's own
instruction file or memory index (`CLAUDE.md`, `GEMINI.md`, `AGENTS.md`, `copilot-instructions.md`,
`MEMORY.md`, resolved through `scripts/lib/agent-dirs.sh`). Check those by hand.

## Steps for an agent

1. Run with `--dry-run` and read the plan: target name, link count, files.
2. Run without it, with `--commit` when the vault is otherwise committed.
   `--commit` commits only the files it changed, per repository, the note's own
   repository first, so other staged work stays staged. If a commit hook refuses,
   the rename stays (it was proved) and the tool says what is uncommitted.
3. Go through the "mentions outside wiki-links" list, if any.
4. Run `bash scripts/checks/check-vault-content.sh` and sync the vault.

## Tests

`test.sh` runs against a throwaway vault and is picked up by the doctor
(`check-skill-tests.sh`): every link form, code left alone, each refusal, the
re-derived id, a link inside a sealed space, the commit per repository, a rename
git records as a rename, a write that fails half-way and is fully restored, and
`--normalize` both listing and applying, a case-only rename (one file on a
case-insensitive disk), a link from the note to itself, and a path in an agent's
instruction file.

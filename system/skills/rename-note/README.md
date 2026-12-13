---
date: 2026-12-12
type: system
tags: [skill, rename-note]
id: daabd0f5-bd14-5ed8-91a7-91fe4502f072
---

# rename-note

Rename a vault note and every wiki-link to it, or change nothing.

## Purpose

A note rename is three changes that must land together: the file moves, its id
(a UUID5 of the path) changes, and every `[[link]]` to it follows. `rename-note`
does all three, proves the result by counting links before and after, and restores
every byte when the proof fails. Names compare normalised (case, Unicode dashes,
NFC), and `--normalize` brings existing names to lowercase kebab-case.

## Usage

```
bin/rename-note <old> <new> [--dry-run] [--commit] [--keep-name]
bin/rename-note --normalize [<vault-dir>] [--apply] [--commit]
```

## Files

- `SKILL.md`: what it checks and the steps for an agent
- `bin/rename-note`: entry point (resolves the vault and agent config dirs)
- `bin/rename_note.py`: measure, move, rewrite, prove, restore
- `test.sh`: runs against a throwaway vault; picked up by the doctor

---
date: 2026-10-16
type: system
tags: [skill, brief]
id: 7d8414bd-f873-5873-be92-fceac38b9a4b
---

# brief

Explain a decision the owner has to make in plain language, like an engineer
briefing a manager.

## Purpose

Agents report in their own language (hashes, flags, scores, paths), so the owner
has to translate before deciding and the honest caveats get lost. A brief has six
fixed parts: what it is, what was found, the options in a plain-language table,
what it costs, an honest caveat, and one line of advice followed by the choice.
It never guesses the meaning of a term the input does not explain, and never
drops an option because its label is unclear.

Agents use it automatically whenever they put a real choice to the owner (see
`system/agent-config/shared.md`, "Decisions for the owner"), and on request.

## Usage

```
/brief
```

or ask: "leg uit als manager", "explain it like I'm a manager", "in gewone taal".

## Hand-offs

- A page: write the brief as a note and render it with `brain-explain`.
- Clickable choices or many related decisions: `decision-page`.
- More depth: `deep-dive`.

## Test

`bash system/skills/brief/test.sh` checks the structural contract (frontmatter,
the six parts in order, the writing rules, the hand-offs, size). It runs with
`scripts/checks/check-skill-tests.sh`.

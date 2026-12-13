---
date: 2026-05-21
type: system
tags: [meta, context, memory]
id: cf2ae652-18f0-5b53-8bfb-1b30a3ce6fce
---

# Context Tiers

Use tiers to keep agent context focused without changing the public/private boundary.

## Baseline

The hot set is anchored to the installed pointer block (`scripts/agentbrain-pointer.sh`). Keep long memory files and reference indexes searchable rather than always loaded:

| Tier | Files | Size (rough chars/4) |
| --- | --- | --- |
| Hot startup | `system/rules.md`, `system/agent-config/shared.md` + client config, `vault/sessions/startup-context.md` | ~10k tokens |
| Warm lookup | `vault/learnings/patterns.md`, `vault/learnings/troubleshooting.md`, `system/skills.md`, `system/architecture.md`, applicable preferences | Load relevant sections on demand |

Skill procedures (`SKILL.md`), the operations index (`system/tools.md`), warm reference (`system/reference.md`), and this tier policy itself load on demand, not hot. Do not promote content to hot unless it is repeatedly needed across sessions.

## Hot context

The canonical hot reading list is **`system/rules.md` Step 1** (identical to the installed pointer block). Hot context should be stable and broadly useful; search the warm files before relevant decisions.

## Warm context

Load on demand when relevant:

- Applicable notes in `vault/preferences/{organization,team,personal}/` (check `When`/`Wanneer` first)
- `vault/learnings/patterns.md` and `vault/learnings/troubleshooting.md` (search for matching sections)
- `system/skills.md` and `system/architecture.md` (task-specific reference)
- `vault/projects/<name>/index.md` and optional project files
- `vault/learnings/`
- `vault/integrations/` and `vault/security/` before credential-sensitive work
- skill reference files and templates

Warm context may contain real user/project knowledge and therefore belongs in `vault/` when private.

## Cold context

Search or summarize only when needed:

- session archives and journals
- `vault/reports/`
- `vault/research/`
- stale or archived notes
- large transcripts or generated artifacts

Cold context should not be pasted wholesale into prompts. Prefer summaries, focused excerpts, file paths, or search-backed lookup.

## Rules

- Public files describe HOW/WHERE only; real WHAT stays in `vault/`.
- Measure before optimizing context tiers.
- Promote cold/warm content to hot only when it is repeatedly needed across sessions.
- If tool, job, or command output is re-injected into agent context, scan or summarize it first and truncate large output.

## Related

- [[rules]]
- [[skills]]
- [[lifecycle]]

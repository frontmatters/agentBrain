---
date: 2026-12-07
type: system
tags: [skill, remarkable, rmapi, templates]
id: c24928c6-4708-5752-ba66-83c144288413
---

# remarkable

Manage a reMarkable tablet's library from macOS, Linux or Windows (Git Bash) through
[rmapi](https://github.com/ddvk/rmapi). The workflow lives in `SKILL.md`; this is the map.

| Script | Does |
|---|---|
| `scripts/rm-setup.sh` | install rmapi for this machine, checked against GitHub's published sha256 |
| `scripts/rm-batch.sh` | read the library tree, check a plan, run it in one paced and logged session |
| `scripts/rm-template.mjs` | write page templates (lined, grid, dots, Cornell, meeting, day planner) as PDFs |

Tests: `scripts/test-rm-setup.sh`, `scripts/test-rm-batch.sh`, `scripts/test-rm-template.sh`;
all three run in the doctor and need no tablet or account.

Linking the account is the owner's step (`rmapi` once, with the code from
my.remarkable.com); rmapi keeps its own token and nothing here reads it.

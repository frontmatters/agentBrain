---
date: 2026-10-18
type: system
tags: [skill, uat]
id: edcca577-2bfa-5155-9df9-36ae10816b93
---

# uat

User acceptance testing that the owner and the agent both tick off. One JSON
file per round holds every test (where, with which account, the steps, what to
expect and where in the code that comes from) and the history of verdicts from
both sides. A versioned local page is rendered from it.

- `SKILL.md`: when to use it and the procedure.
- `uat.mjs`: the CLI. `new` starts a round, `render` builds the page, `tick`
  records the agent's verdict, `sync` takes the owner's answers and attachments
  from the live page into the history. The live page is served by the
  decision-page skill's `serve.mjs`.
- `test/uat.test.mjs`: tests, run with `node --test system/skills/uat/test/uat.test.mjs`.

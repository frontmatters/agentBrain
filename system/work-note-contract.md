---
date: 2026-08-20
type: system
tags: [work-note, contract, discipline, prince2, kanban, scrum]
id: 44b8c0d5-432c-5b72-85d1-7e1c70e45d24
---

# Work-note content contract

What a work note must contain to be well-conceived, not just well-formed. The
identity layers (uuid5, frontmatter) guarantee a note is valid; this contract
guarantees it states a reason, a done-definition and a state. Derived from
PRINCE2 (continued business justification), Scrum (the "so that" value and the
Definition of Done) and Kanban (explicit workflow state and policies).

Applies to the work types: `backlog`, `project`, `task`, `spec`, `decisions`.
It does not apply to `learning`, `reference`, `device`, `integration`,
`session`, `feedback` (those carry their own structure or none).

## The contract

Two tiers. MUST is blocking for notes born under the rule; SHOULD is always
advisory (WARN). Enforcement is phased in with the grandfather clause, so old
notes are surfaced as debt, not blocked. See `system/ratchets.md`.

### MUST (blocking for notes dated on/after the cutover)

| Field | Where | Framework anchor | Why |
|---|---|---|---|
| Problem / why | body `## Problem` | PRINCE2 business justification, Scrum "so that" | A work item without a stated problem is a solution looking for a reason. It is also what justifies its priority. |
| Acceptance criteria | body `## Acceptance criteria` | Scrum Definition of Done | Without a done-definition, "done" is an opinion. |
| Status | frontmatter `status:` | Kanban workflow state | An item with no column is invisible to flow. |

### SHOULD (always WARN, never blocks)

| Field | Where | Framework anchor |
|---|---|---|
| Owner | frontmatter `owner:` | RACI, PRINCE2 roles |
| Priority / value | frontmatter `priority:` | WSJF, MoSCoW |
| Dependencies | frontmatter `depends_on:` | Kanban, PRINCE2 |
| Risks / assumptions | body `## Risks` | PRINCE2 risk |

## Per-type reading of the MUST set

- `backlog`, `task`: literal. Problem, acceptance criteria, status.
- `project`: Problem is the reason the project exists; Acceptance is the
  project-level Definition of Done; Status is the lifecycle state.
- `spec`: Problem is the motivation; Acceptance is the success criteria.
- `decisions`: Problem is the decision context; Acceptance is the criteria the
  decision must satisfy (the ADR consequences check).

## Cascaded readiness and completion (DoR / DoD)

Use the smallest applicable checklist for each slice. This is a working agreement,
not extra required note fields or a new status machine. The MUST fields above
remain the structural contract; `## Acceptance criteria` states *what* success
looks like for this task. DoR/DoD state *when to start* and *what evidence is
needed to call it done*. A small reversible change should stay small.

**Base DoR (before implementation):**
- State the problem, desired outcome and concrete acceptance criteria (in the
  task note when there is one; otherwise in the request). Check that the work is
  still needed and identify the repo/scope and known constraints.
- Know who owns the task and whether a dependency or decision blocks it. If a
  missing choice changes the outcome, ask; do not invent an answer. A discovery
  task may start with an open question and finish with options instead of code.

**Base DoD (before reporting done):**
- Meet the acceptance criteria; run relevant checks and report their actual
  results or explicitly say what could not be checked and why. Do not call an
  unverified claim proven.
- Leave a reviewable change with its scope, evidence and residual risks; update
  the task/project record when it exists. Unmet criteria remain open or blocked,
  not hidden in a success summary.

**Add only the layers the change touches:**

| Trigger | Extra DoR | Extra DoD |
|---|---|---|
| UI change | Intended states and visual reference/goal are known. | Inspect a rendered screenshot (including relevant narrow/empty/error states); report visual evidence. |
| Security, secrets or client data | Data owner, allowed access, disclosure destination and blast radius are clear before access. | Check permissions, leaks and safe handling; document the evidence without exposing private data. |
| Parallel agents | Split ownership and paths; arrange separate branches/worktrees for overlapping code. | Integrate and revalidate the combined result; a passing subtask does not prove the parent done. |
| Release, migration or deploy | Approval, environment, prerequisites and rollback path are explicit. | Verify the deployed state and recovery path separately; a green local test is not proof of a live release. |

A completed implementation is **not** authorization to merge, publish, deploy or
send data to a model. Keep those gates separate and follow the existing owner
and space policies. Do not impose every layer on every task, claim a numeric
certainty threshold, or automate approvals from a checklist.

## Enforcement

`scripts/check-work-note-structure.sh` sources `scripts/lib/grandfather.sh` and
judges each work note against the cutover in `system/ratchets.md` (2026-08-21):

- `enforce` (note dated on/after cutover): a missing MUST field is a FAIL.
- `warn` (older note): every miss is a WARN, the run does not fail.
- `exempt` (no date): skipped.

SHOULD fields are WARN for every note regardless of verdict. The check runs
standalone; it is not part of `scripts/checks/doctor.sh`, so older notes with MUST gaps never fail the doctor run.

## Scaffold

`scripts/new-note.sh` emits the MUST body sections and the frontmatter fields for
the work types, so the right structure is the default. The body headings are
English; the check also accepts Dutch variants so existing notes still pass.

## Retrofit

`scripts/retrofit-work-notes.sh` lists the WARN backlog (old notes missing MUST
fields) and, per note, inserts the missing stubs on request. Retrofit is
opportunistic, never forced.

## Related

- `system/ratchets.md` — the grandfather methodology and the rule registry.
- `scripts/check-work-note-structure.sh` — the enforcing check.
- `scripts/new-note.sh` — the scaffold (discipline framework Layer 2).

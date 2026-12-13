---
name: promote
description: >-
  Move artifacts between mirror subfolders in agentBrain — vault/X/ ↔ system/X/
  for the 5 canonical mirror folders (addons, agent-config, integrations,
  pi-config, skills). Use when graduating a private/experimental artifact to
  the canonical system framework, or when demoting one back to private
  experimentation. Triggers: "promote this", "demote", "move to system",
  "graduate skill", "make this canonical".
---

# promote / demote

Path-swap mirror-folder skill. See `SPEC.md` (v1.1.0) for the full design.

## Location

```
~/agentBrain/system/skills/promote/
```

## Quickstart

```bash
# Promote a tested skill from local to system
bash bin/promote $BRAIN_DIR/vault/skills/yt-digest

# Demote a system integration back to private
bash bin/demote $BRAIN_DIR/system/integrations/lightpanda.md
```

## Experimental artifacts: two uses first

A skill or add-on that carries an `experimental:` block (in its `SKILL.md`, or
an add-on's `manifest.md`) is promoted only once it proved useful twice:

```yaml
experimental:
  since: 2026-10-18
  uses: [first-study-2026-10-18, second-study-2026-11-02]
```

- **Fewer than 2 `uses`: stop.** Tell the owner how many uses are recorded and
  that promotion needs two. Do not promote unless the owner explicitly
  overrides; only then pass `--allow-experimental`.
- **On promotion the block is removed**: the artifact graduates and ships
  without it.
- Both promote paths enforce this: `bin/promote` (skills and add-ons via the
  mirror move) and `bash scripts/addons.sh promote <id>` (add-ons, with id
  regeneration). Each refuses with exit 1 before moving anything.
- Block and rule: "Experimental skills and add-ons" in `system/skills.md`;
  the doctor's `check-skill-experimental.sh` flags experiments that wait too long.

## After every promote/demote: ksc aftercare (MANDATORY)

`bin/promote` is a pure path-swap. The agent executing this skill MUST
complete the ksc aftercare (see `system/versioning.md`) in the same session,
for skills AND addons alike:

1. **Fix internal paths** in the moved artifact (`vault/...` ↔ `system/...`
   references inside SKILL.md, manifests, scripts).
2. **Update the index**: `system/skills.md` (skills) or the addon registry
   (addons); on demote, remove the entry.
3. **CHANGELOG entry** under `## [Unreleased]` in `CHANGELOG.md` — no
   version bump (releases are assembled, not streamed).
4. **Commit both sides** with conventional messages: the public repo
   (addition/removal) and the private vault (counterpart).
5. **Re-point ALL agent symlinks** — Claude (`~/.claude/skills/`), Pi
   (`~/.pi/agent/skills/`), Copilot (`~/.copilot/skills/`), and any other
   detected agent — and run the artifact's own tests from the new location.
6. **Add the public-repo hygiene files** the system side requires: a
   `README.md` in the artifact root (and in subdirs that hold content, like
   `templates/`). The README check in `brain doctor --dev` enforces this.
7. **Run `brain doctor --dev --summary`** in the agentBrain source to prove the
   promote is complete; its skill-link and README checks catch exactly the
   steps people skip.

Presenting a promote as done without these steps is incomplete work.

## Status

Spec complete (v1.1.0); implementation v1.1.1 in place, all 7 smoke tests
from SPEC §9 pass. A possible next step is to
automate the ksc aftercare in `bin/promote` itself (checklist output or
`--ksc` flow) so the guarantee stops depending on agent discipline.

## Related

- `bin/demote` is a symlink to `bin/promote`; the script dispatches on the name it was called by (`$0`)
- Target paths are computed by stripping one layer prefix and prepending the other
- `--force` moves an existing target to a central trash directory instead of removing it
- `--allow-experimental` is the owner's override of the two-uses gate; `test.sh` covers the gate

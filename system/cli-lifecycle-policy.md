---
date: 2026-10-15
type: system
tags: [cli, lifecycle, policy]
id: 422e2014-1e91-54b0-8cbf-f7e2e1882e58
---

# Lifecycle policy for brain commands

This policy applies to new or substantially changed `brain <resource>` commands and to the scripts and add-ons behind them. It is **not** the project PDCA lifecycle (`system/lifecycle.md`). Existing commands are reviewed when touched, not declared compliant retroactively.

## Design contract

1. **One owner per resource.** State where the source of truth lives, which files are generated, which are local to a machine, and what is shared. Never store private host/project/credential data in public code or examples. Do not maintain the same mutable value in two sources.
2. **Complete user journey.** Document discovery (`list`/`status`), creation, inspection, edit, deactivation, reactivation where meaningful, and removal. If an action is intentionally absent, say why and give a safe manual path. A CLI that only creates a resource is not lifecycle-complete.
3. **Separate states.** `disable`/`retire` stops active use while preserving history. `remove` unlinks machine-local or generated config. `purge` permanently erases owned data and requires a distinct, explicit confirmation. Never conflate these, and never infer permission for remote deletion from a local removal request.
4. **Source before projection.** Edit the authoritative source, then regenerate managed outputs. Keep manual settings and credentials out of the generated region. A sync on another machine is a separate, explicit step unless the command clearly advertises otherwise.
5. **Preview, validate, apply, verify.** Mutations that affect access, services or multiple files offer a read-only preview. Refuse conflicts and malformed inputs before writing. Replace generated files atomically; keep or document a rollback for destructive migrations. Provide `check` for read-only drift detection and an observable success test. Do not label a warning or an untested remote as success.
6. **Scope and identity.** Prefer stable resource IDs to display names; renaming an alias must not silently rename the backing resource or invalidate note IDs/links. No command may spread local authentication material to other machines by default.
7. **Idempotence and ownership.** Re-running `apply` produces the same result. Removal touches only files or marked sections the command owns. Foreign configuration is a conflict to report, not a candidate for cleanup.

## Before shipping a new brain command

In its accompanying README/help, include a small lifecycle table (create, inspect, edit, pause/retire, remove, restore if applicable) and the exact ownership/rollback boundary. Test at least: a clean install, repeat apply, edit, removal, conflict with foreign state, a failed validation that leaves the previous state unchanged, and a machine without the optional resource. If a row is not implemented, label it **not implemented** instead of implying coverage.

Apply this policy proportionately: a read-only command needs no fictitious delete verb. Do not invent irreversible operations solely to fill the table. Opt-in mechanisms should not run on every `brain` setup, update, or vault pull unless the owner explicitly chooses that behaviour.

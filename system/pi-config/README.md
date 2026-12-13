---
date: 2026-05-17
type: system
tags: [pi-agent, setup, public-framework]
id: fad7ed93-4907-511a-988c-63ea443b7933
---

# Pi Config

Public Pi config contains generic setup helpers only.

## Public-safe contents

- `scripts/installer/bootstrap/macos.sh` — generic macOS bootstrap
- `agents.md` — Pi-specific entry point that points back to canonical `system/rules.md`
- `bin/pi` — optional wrapper that reports newer Pi versions and points to safe side-by-side updates
- docs that explain where private config belongs
- templates with placeholder values only

## Private contents

Real Pi provider extensions, model preferences, credentials, integration notes, migration notes, session logs, and machine-specific settings belong in:

```text
vault/pi-config/
vault/integrations/
vault/security/
```

`vault/pi-config/models.json` holds the real Pi `models.json` (custom providers, remote hosts, API keys; `local/pi-config/` is the pre-rename alias). `scripts/configure-pi.sh` merges it into `~/.pi/agent/models.json` on install, see [Custom models](#custom-models-modelsjson).
## Pi auto-update wrapper

The optional wrapper is installed to:

```text
~/.pi/agent/bin/pi
```

Put `~/.pi/agent/bin` before Bun/npm paths in `PATH`. The wrapper:

- skips checks for `pi update`, `--offline`, print/json/rpc modes, and non-interactive shells
- checks npm for a newer Pi version
- prints the safe `brain tool-update pi stage/check/switch` commands when an update exists; it never updates Pi while a session is running
- can be disabled with `PI_AUTO_UPDATE=0`
- finds the real `pi` on `PATH` but skips itself under any spelling (symlinks resolved) and cmux's per-surface shims (`*/cmux-cli-shims/*`); those forward back to `PATH` lookup and used to cause an endless exec loop
- refuses re-entry: it exports `AGENTBRAIN_PI_WRAPPER_PID=$$`, and finding its own PID there on entry means an unknown launcher sent it back to itself in the same process, so it stops with exit 126 instead of looping. A nested `pi` started from a running Pi is a new process and passes. Override the lookup with `PI_REAL_BIN=/path/to/pi`

## Custom models (models.json)

Pi reads custom providers from `~/.pi/agent/models.json`. `configure-pi.sh` carries the brain's model preferences onto every machine:

- Source of truth: `vault/pi-config/models.json` (private, synced between machines via `scripts/sync/sync-vault.sh`; the legacy `local/pi-config/models.json` path is still accepted).
- On install, `configure-pi.sh` merges it into `~/.pi/agent/models.json` with a provider-level upsert: providers already configured on the machine keep their local definition, missing providers are added, nothing is deleted.
- Invalid JSON in either file skips the merge with a warning; the machine's `models.json` is never overwritten wholesale.
- Local Ollama models need no entry here: the `ollama-discovery` extension registers them automatically at startup (`ollama serve`; custom host via `OLLAMA_HOST`). Fragment entries are only needed for non-Ollama servers (vLLM, LM Studio, proxies) or remote hosts.
- Login credentials (`auth.json`) are deliberately per-machine and never synced: run `/login` in Pi on each machine.

## Post-install compatibility patches

`skills/pi-postinstall-patch/` contains a versioned Agent Skill and helper script for local Pi compatibility patches after `pi update`.

Use it when a local Pi install hits known Node 18 / Copilot compatibility failures:

- GitHub Copilot login fails with `Unexpected token '', "�` from gzip-compressed JSON bytes.
- `pi-tui` fails on RegExp `/v` flags in Node 18.
- Undici expects `global.File` or `markAsUncloneable` support that is missing in the active Node runtime.

Manual run:

```bash
bash ~/.pi/agent/skills/pi-postinstall-patch/scripts/apply-pi-postinstall-patches.sh
```

Verify the gzip JSON helper:

```bash
node --test ~/.pi/agent/skills/pi-postinstall-patch/tests/gzip-json.test.mjs
```

The wrapper no longer performs automatic Pi upgrades or post-install patching. After `brain tool-update pi finish`, run the patch script manually if needed. This mechanism is public-safe because it stores only generic patch logic.

## Secrets-helper

The bootstrap can optionally install a secrets-helper from a local environment variable:

```bash
export SECRETS_HELPER_REPO="https://github.com/<owner>/<repo>.git"
export SECRETS_HELPER_VERSION="vX.Y.Z"
export SECRETS_HELPER_RUN_SETUP=0
bash scripts/installer/bootstrap/macos.sh
```

Do not commit the real private repo URL or local credentials to the public layer.

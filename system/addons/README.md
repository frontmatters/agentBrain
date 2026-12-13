---
date: 2026-05-21
type: system
tags: [meta, addons]
id: 5a22279d-c4a9-58bb-b19d-b4db4532046f
---

# Add-ons Layer

Opt-in, agent-agnostic tools that enrich agentBrain without becoming core
dependencies. Public registry here; private machine state in `vault/addons/`.

## Layout

- `system/addons/<id>/manifest.md` — registry entry (frontmatter = schema).
- `system/addons/<id>/SKILL.md` — optional skill for clients that support skills.
- `system/addons/<id>/CHANGELOG.md` — per-addon changelog (see convention below).
- `vault/addons/<id>/enabled` — touch file; present means enabled (created by `addons.sh`).

## Changelog convention

Every addon SHOULD carry its own `system/addons/<id>/CHANGELOG.md` — not just a
mention in the repo-wide `system/pi-config/extensions/CHANGELOG.md` or a git
commit message. Reason: addons are distributed as standalone
zips (`addon-<id>-v<version>.zip`) installed via `addons.sh install <id>` on
another machine — that consumer has the zip contents only, **not this repo's
git history**. Without an in-package changelog, they have no way to see what
changed between versions; `git log` on this repo isn't reachable from a bare
zip install.

- Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) —
  `## [Unreleased]` at the top, then `## [x.y.z] - YYYY-MM-DD` headings
  newest-first, with `### Added` / `### Changed` / `### Fixed` /
  `### Removed` / `### Security` subsections as applicable.
- Versioning: [Semantic Versioning](https://semver.org/spec/v2.0.0.html) —
  the `[x.y.z]` in each heading must equal `manifest.md`'s `version:` at that
  point in history. MAJOR = breaking change to the addon's interface/output,
  MINOR = backward-compatible feature, PATCH = backward-compatible fix.
- Bump the entry in the **same change** that bumps `manifest.md`'s `version:`.
- The addon packager ships every git-tracked file in the addon directory, so
  a committed `CHANGELOG.md` is included; no packaging changes needed.
- `/addon-create` scaffolds `CHANGELOG.md` alongside `manifest.md`/`README.md`
  for every new addon (see that skill's template).

## Skill wiring (addon SKILL.md → agent skill dirs)

An addon's `SKILL.md` is symlinked into every detected agent's native skill
dir with the same mechanism used for `system/skills/<name>/SKILL.md` and
`vault/skills/<name>/SKILL.md` — one source, many connectors, no manual
copy-paste. A bundled addon's skill lands as
`SKILL.md -> .../system/addons/<id>/SKILL.md` (a registry-installed one as
`.../vault/addons/<id>/SKILL.md`) under
`~/.claude/skills/<id>/`, `~/.copilot/skills/<id>/`, and `~/.pi/agent/skills/<id>/`.

Unlike `system/skills/` and `vault/skills/`, an addon's skill is **only**
linked while the addon is enabled (`vault/addons/<id>/enabled` present) — the
link is created/removed automatically by:

- `bash scripts/addons.sh enable|disable <id>` — syncs addon links for detected
  Claude Code, Copilot CLI and Pi installations (`sync-addons` in
  `scripts/setup/setup-skills.sh`), without reconfiguring Pi's extensions.
- `bash system/skills/skills/bin/skills sync` — full re-wire pass (also
  checks `system/skills.md` index parity).
- Initial/full Pi configuration remains in `configure-pi.sh` (own skills dir +
  ignore list). Both paths share the linker in `scripts/lib/skills.sh`.

So: scaffold a skill-bearing addon with **/addon-create**, `enable` it, then
it is a first-class agentBrain skill indistinguishable in wiring from a
`system/skills/` one — no separate symlink step needed.

## Commands

```bash
bash scripts/addons.sh status         # list add-ons + state (+VERSION/SOURCE columns)
bash scripts/addons.sh status --remote # adds an UPDATE column (fetches registry indexes)
bash scripts/addons.sh search [term]  # merged view: bundled + local + all registries
bash scripts/addons.sh install <id>   # privacy prompt -> install -> enable -> check
bash scripts/addons.sh update <id>    # fetch a newer version from the registries (explicit)
bash scripts/addons.sh new <id> [name] # scaffold your own addon into vault/addons/<id>/
bash scripts/addons.sh enable <id>    # enable only
bash scripts/addons.sh disable <id>   # disable
bash scripts/addons.sh check [<id>]   # runtime health of enabled add-ons
bash scripts/addons.sh test [<id>]    # validate manifest + health, per add-on or all
```

## Registries (distribution)

addons.sh discovers addons from **two local roots** — `system/addons/` (bundled
with the framework) and `vault/addons/` (your own + everything you install) —
and from any number of **registries**: a Docker-style "app store" model.

A registry is just a URL to a static `index.json`. The **default** registry —
the one used when you don't pin, and the tie-winner for same-`id` addons — is
built in (like npm's `registry` or cargo's `registry.default`). Add more with
`addons.sh registry add <name> <url>`.

```bash
bash scripts/addons.sh registry list                  # default + named registries
bash scripts/addons.sh registry add <name> <url>      # add a named registry
bash scripts/addons.sh registry remove <name>         # remove a named one
bash scripts/addons.sh registry default [<url>|reset] # per-machine default (devs: point at a private mirror)
```

### A private registry

A registry that needs a token, such as a private Gitea or GitHub repository,
names where the token lives, never the token itself:

```bash
# store the token once, in the macOS keychain
security add-generic-password -a "$USER" -s MY_REGISTRY_TOKEN -w
bash scripts/addons.sh registry add private <url-of-index.json> --token-from keychain:MY_REGISTRY_TOKEN
# or from an environment variable (Linux, CI)
bash scripts/addons.sh registry add private <url> --token-from env:MY_REGISTRY_TOKEN
# the default registry takes the same option
bash scripts/addons.sh registry default <url> --token-from keychain:MY_REGISTRY_TOKEN
```

- `registries.json` (or `default-token-from`, beside `default-url`) stores only
  the reference. `registry list` shows it in the TOKEN column.
- The token reaches `curl` through a temporary mode-600 config file, never the
  command line, so it does not show up in a process list.
- It is sent as `Authorization: token <token>`, and only to the registry's own
  origin (scheme, host and port). An add-on zip hosted on another host is
  downloaded without it.
- `registry add` and `registry default` refuse a URL with credentials in it
  (`user:pass@host`, or a `token=` query parameter).
- A reference that does not resolve (keychain entry or variable missing) makes
  that registry "unreachable"; it is never fetched without the token instead.

Named registries live in `vault/addons/registries.json`. The **default** is
always resolved dynamically (precedence: `ADDONS_DEFAULT_URL` env >
`vault/addons/default-url` > the baked-in public GitHub default), so re-pointing
it always takes effect and is never frozen by adding other registries. Because
`vault/` is excluded from releases, your personal default never changes the
shipped default for anyone else. Downloaded addons unpack into
`vault/addons/<id>/` — outside git and releases — so an update can't clobber or
leak them.

### index.json contract

```json
{
  "registry": "agentbrain",
  "updated": "2026-06-12T00:00:00Z",
  "addons": [
    {
      "id": "youtube-digest",
      "name": "YouTube Digest",
      "version": "1.0.0",
      "url": "https://github.com/OWNER/REPO/releases/download/addon-youtube-digest-v1.0.0/addon-youtube-digest-v1.0.0.zip",
      "sha256": "…",
      "privacy": "sends-docs"
    }
  ]
}
```

Every install verifies the downloaded zip's `sha256` against the index; a
mismatch hard-fails and unpacks nothing.

### Dupe & version rules

1. **Newest wins within one registry** (semver via `sort -V`).
2. **The default registry beats named ones** for the same `id` — a named
   third-party registry can never silently shadow a default addon
   (dependency-confusion guard).
3. **Pin explicitly** to override: `addons.sh install <registry>/<id>`.
4. `search` shows all sources for a dupe, newest first, marked `← newest`.
5. `install` always prints which source it chose.

### Distributing your own addons (three routes)

1. **Local only** — `addons.sh new <id>` scaffolds into `vault/addons/<id>/`;
   it shows up in `status` immediately and the full lifecycle works. Nothing
   leaves your machine.
2. **Your own registry**: package the addon as a privacy-scanned
   `addon-<id>-v<ver>.zip` + `.sha256`; `bash
   scripts/registry-index.sh --url-template <tpl> --dir <zips> --out index.json`
   generates the index. Host it anywhere; others add it via `registry add`.
3. **Public store** — open a PR against the `agentbrain-registry` repo; the
   registry's publish pipeline regenerates the index.

The framework installer ships **only essential addons**
(`scripts/lib/essential-addons.txt`); everything else is distributed through
registries.

## Testing an add-on

```bash
bash scripts/addons.sh test <id>      # manifest validation + runtime health for one add-on
bash scripts/addons.sh test           # same, for every registered add-on
bash scripts/checks/check-addons.sh <id>     # static manifest validation only
```

`test` always runs static validation; it adds a runtime health check when the add-on is
enabled, and is static-only (still PASS) when the tool is not installed — so a manifest
can be validated without installing anything.

An add-on may include `doctor-tests.txt` beside its manifest: one relative
`tests/test-*.sh` path per line. The full framework doctor runs every declared
suite in every present add-on, whether enabled or not. Static manifest validation
rejects missing or out-of-add-on test paths. Keep the regular `test:` field for
`addons.sh test`.

When a manifest declares a `test:` field, `addons.sh test` also runs that suite from the
add-on directory — but only if its runtime (the first word of the command, e.g. `bun`) is
on `PATH`; otherwise it falls back to static validation. Example: `test: bun test`,
`test: bash tests/test-install.sh && bash tests/test-build.sh`.

## Manifest schema

| Field | Required | Values |
| --- | --- | --- |
| `id` | yes | must equal the directory name |
| `name` | yes | display name |
| `install` | for `self`/`config-entry` | shell command |
| `command` | for health check | binary checked via `command -v` |
| `privacy` | yes | `local` \| `local-only` \| `sends-docs` \| `sends-all` |
| `install_method` | yes | `self` \| `ai-driven` \| `config-entry` |
| `kind` | yes | `framework` \| `adapter` \| `vendored`: where the code comes from. Each kind requires its own fields; see **Add-on kinds** below |
| `os` | optional | space/comma-separated `macos` \| `linux` \| `windows` \| `any`; **absent = cross-platform (any)** |
| `test` | optional | shell command run from the add-on dir (its own test suite) |
| `support.<client>` | optional | `full` \| `rules` \| `none` \| `unknown` (agent axis; use `os` for the platform axis) |
| `outputs` | optional | list of produced artifacts |
| `author` | optional | attribution handle; **absent = the vault maintainer** (brain.json `maintainer`). Stamp it only when adopting someone else's addon |
| `upstream` | `vendored` | source URL of the third-party content (repo/gist), for provenance |
| `upstream_version` | `vendored` | tag, commit or date of the copy (or `unknown` when it follows upstream `latest`) |
| `wraps` | `adapter` | name of the standalone tool the add-on wraps |
| `wraps_source` | `adapter` | the tool's factory or repository, as a path or URL **without credentials** (user info in a URL is a FAIL) |
| `wraps_version` | `adapter`, when it depends on one | pinned or minimum version of the wrapped tool (e.g. `">=0.22,<0.30"`) |
| `license` | optional; required for `vendored` | SPDX id (`Apache-2.0`, `MIT`, `PolyForm-Noncommercial-1.0.0`, …); **absent = the framework default (`Apache-2.0`)**. Stamp it when adopting an addon under a different license |
| `provides` | optional | space/comma-separated skill names this add-on puts into an agent's skills dir itself, outside `setup-skills.sh` (a marketplace install, its own installer). While the add-on is enabled, `check-skill-links.sh` counts them as known instead of warning that they live outside agentBrain |
| `requires` | optional | space/comma-separated addon ids this addon depends on; each must be a known addon (check-addons enforces). Runtime is **soft**: `addons.sh check` warns when a required addon isn't enabled — install is never blocked |
| `runtime_requires` | optional | space/comma-separated external runtime capabilities (`ollama`, `uv`, `devbox`, …); each must be a known `platform_has` capability (check-addons enforces). `addons.sh check` warns when missing; enabling an add-on offers to install them (opt-in). |
| `shorthand` | optional | lowercase handle; while the addon is **enabled**, surfaces as a glossary term (`<short>` → the addon's name). Precedence: user-local > core (`ab`,`moc`) > addon-derived |
| `deprecated` | optional | block marking this addon superseded — see **Deprecation** below |

### Deprecation

A renamed, replaced, or retired addon (or skill) carries a `deprecated:` block
instead of being deleted outright — the artifact keeps working during a window,
`addons.sh status` (and `skills list`) surface a notice, and only after
`remove_after` is it removed. The **same block shape** works in an addon
`manifest.md` and in a skill's `SKILL.md` frontmatter.

```yaml
deprecated:
  since: 2026-08-16          # required — when it was deprecated
  reason: renamed            # required — renamed | replaced | merged | discontinued
  replaced_by: youtube-digest # required UNLESS reason=discontinued (then omit)
  remove_after: 2026-11-16   # optional but recommended — the removal window
```

- `reason` is the anchor: it makes the **no-successor** case expressible.
  `discontinued` means the artifact is going away with **no replacement** — then
  `replaced_by` is omitted and the notice reads "removed after X, no replacement"
  instead of "use X".
- `replaced_by` is a bare addon-id or skill-name (the successor), not a path.
- Renames are the common case (`repo-distill` → `scanman`, `youtube-knowledge` →
  `youtube-digest`): `reason: renamed` + `replaced_by: <new-name>`.
- `check-addons.sh` validates the block; `addons.sh status` renders the notice.
- `check-deprecations.sh` (doctor-wired) scans every frontmatter artifact for these
  blocks and **warns once `remove_after` passes** — extend its `SCAN_GLOBS` to cover
  a new artifact type (agent-config, pi-config, themes, …); frontmatter-only.

#### Experimental (the start of the lifecycle)

The opposite end has a block too. An own add-on scaffolded with
`addons.sh new` starts with an `experimental:` block (`since`, `uses`,
optional `promote_when`) in its SKILL.md or manifest.md, and `addons.sh
promote` needs two recorded uses before it moves it into `system/addons/`.
See "Experimental skills and add-ons" in `system/skills.md`.

#### Runtime deprecation (non-frontmatter artifacts)

The block above only reaches things with frontmatter (addons, skills). **CLI
entrypoints, renamed subcommands, and shell scripts have no frontmatter** — so
the old name emits a runtime notice instead. The old path keeps working and
prints one standardized stderr line (same wording as `addons.sh status`), then
runs as before. Helper: `scripts/lib/deprecation-notice.sh`.

```bash
. "$(cd "$(dirname "$0")/../../.." && pwd)/scripts/lib/deprecation-notice.sh"
deprecation_notice old-name new-name 2026-11-16 renamed   # then run the old path
```

For **one binary reached under an old name via a symlink** (e.g.
`bin/yt-knowledge` → `yt-digest`), detect the invocation name and warn:

```bash
case "$(basename "$0")" in
  yt-knowledge) deprecation_notice yt-knowledge yt-digest 2026-11-16 renamed ;;
esac
```

Non-bash runtimes (bun/node/python) mirror the same line to stderr and continue.
Silence any of it with `AGENTBRAIN_NO_DEPRECATION_NOTICE=1`. Still file a dated
removal backlog for `remove_after` — the runtime notice nags the user, the backlog
nags the maintainer.

**Attribution.** First-party addons omit `author:` — `addons.sh status`/`search`
render the vault **maintainer** (from `brain.json`, never hardcoded) in the AUTHOR
column, and `registry-index.sh` stamps it into the published index. When you adopt a
third-party addon, record its author (`author: <handle>`, plus `upstream:` if known)
and add a **Credits** line to its README. Example: `chatgpt-import` →
`author: ultimate_tagger`.

Static validation: `scripts/checks/check-addons.sh` (doctor-wired). Doctor never fails on a
missing add-on; `addons.sh check` fails only when an *enabled* add-on is broken.

## Add-on kinds

`kind:` records where an add-on's code comes from. It is a separate axis from
the structural types below: a `tool` can be `framework` (event-bus) or `adapter`
(graphify). Decide it from the add-on's files (README, install script, provenance
notes), not from its name. The classification of every add-on, with the reason
and the file that shows it, is in [`KINDS.md`](KINDS.md).

| Kind | Meaning | Required fields |
| --- | --- | --- |
| `framework` | Code written for agentBrain that runs only inside it, with no separate repository or factory | `test:` naming a suite that exists. A named path must resolve; a runner that finds its own tests (`bun test`) needs a test file in the add-on |
| `adapter` | A thin agentBrain layer around a standalone tool that has its own repository or factory, such as a CLI the owner also uses on its own | `wraps:` (the tool's name), `wraps_source:` (factory or repository, path or URL, no credentials), and `wraps_version:` (pin or minimum) when the add-on depends on one |
| `vendored` | The main content is written and owned by a third party (copied or wrapped upstream skills or code) | `upstream:` (URL), `license:` (SPDX id or `see upstream`), `upstream_version:` (tag, commit or date of the copy) |

Where two kinds could fit, a third-party **program** the add-on installs or
calls makes it an `adapter`, and third-party **content** that *is* the add-on
(skills, rulesets, a copied script) makes it `vendored`.

When a required value cannot be found, write `unknown` rather than guessing.
`check-addons.sh` prints a `WARN <id>: <field> is 'unknown'` line for it, so
the gap stays visible. An `unknown` is a warning, not a pass. A missing field,
an empty field or a kind outside the three is a FAIL.

## Add-on types and structure contract

Every add-on is one of four types. The type determines what MUST exist in its
directory. When writing or upgrading an add-on, find the row and provide
exactly what it requires — no more, no less.

| Type | Examples | MUST have | MUST NOT |
| --- | --- | --- | --- |
| **registry-pointer** — points at an external tool/skill collection; nothing runs locally from this dir | anthropic-skills, impeccable, trailofbits-skills, understand-anything, routa, agent-browser | `manifest.md` + `README.md` documenting: what it is, upstream URL, license, install per client, **uninstall**, version-pinning advice, supply-chain note | local code, install.sh |
| **tool** — self-contained CLI/runtime in this dir | youtube-digest, graphify, agentbrain-mcp, headroom-proxy, event-bus | `manifest.md` (`install:` that works from vault root), `README.md`, `bin/<id>` entrypoint, tests + `test:` field, uninstall path (script or documented inverse) | hardcoded agent paths unless declared in `support:` |
| **behavior** — installs hooks/config into an agent | claude-memory-redirect, extract-learnings, session-journal, git-email-guard | everything from *tool* minus `bin/` , plus `install.sh` **and `uninstall.sh`** (true inverse: removes every hook/config line install added), `support:` declaring exactly which agents it patches | silent skips when the target agent is missing — print what was skipped |
| **scheduled** — any of the above with a `schedule:` block | weekly-review, youtube-digest | `bin/<id>` (launchd entrypoint), non-interactive operation (no prompts on the scheduled path), a documented "what happens when a dependency is missing at 03:00" answer | interactive prompts reachable from the scheduled entrypoint |

Universal rules (all types):
- `id` equals the directory name; manifest frontmatter is the schema.
- The `privacy:` value describes what the add-on **itself** causes to leave the
  machine (`local` | `local-only` | `sends-docs` | `sends-all`). When in doubt,
  pick the more conservative value and explain in the README. `local-only` is
  stricter than `local`: nothing leaves the machine and the outputs are meant
  to stay on it (per-machine state, secrets, recordings). It is not a sync exclusion: `sync-vault.sh`
  commits the whole vault, so an output written into the vault travels with a
  vault push unless the vault's `.gitignore` excludes it. Say in the README
  where the add-on writes.
- Any file path named in the manifest (`install:`, `test:`, `command:`-script,
  `schedule.entrypoint`) must exist. A manifest that references a missing file
  is a FAIL.
- Errors must be loud: a missing dependency prints the install command and
  exits non-zero (or, for hooks, exits 0 but logs what it skipped). Never
  `|| true` away a failure without writing a line to stderr.

### Python in add-ons

Pick the case; never run pip against the system Python, in any form
(`pip3 install`, `python3 -m pip`, `--break-system-packages`).

| Case | How |
| --- | --- |
| 0. Bash or existing tooling fits | No Python. Match the language of the neighbouring code. |
| 1. Standard library only | `python3 script.py`. No uv needed; runs where uv is absent (Pi, NAS). |
| 2. Script with third-party packages | PEP 723 block in the script: pinned versions (`~=`), `requires-python`, `[tool.uv] exclude-newer`. Call it from the wrapper with an explicit `uv run --script <path>` (do not rely on an `env -S` shebang). No uv: fail loudly with the install command, never fall back to `python3`. Declare `runtime_requires: uv`. Sensitive or published scripts also commit a lockfile (`uv lock --script`) and run with `--locked`. |
| 3. Global CLI tool | `uv tool install <pkg>` / `uvx <tool>`. |
| 4. Long-running service or project | Its own uv venv or `uv init` + `pyproject.toml`; devbox + uv only as a pilot. |

Reference implementations, all registry add-ons (`addons.sh install <id>`):
`session-map` (`lib/encrypt_vault.py`, case 2 with a lockfile),
`brain-infographic` (`lib/shoot.py`, case 2), `graphify` (case 3) and
`headroom-proxy` (case 4). A PEP 723 script downloads its packages on first
run, not at install time: an add-on that relies on it should resolve once in
`install.sh` and must not be on by default. Browser binaries (Playwright's
Chromium) are not Python packages: install them with the same pinned version.

## Maturity rubric (target: every add-on ≥ 8.0)

Score each add-on on 8 criteria. Re-score after every change.

| # | Criterion | Max |
| --- | --- | --- |
| 1 | Manifest complete & honest (`support:` matches reality) | 1.0 |
| 2 | README: frontmatter, install/usage/uninstall/troubleshooting | 1.0 |
| 3 | Install/uninstall robust & idempotent | 1.5 |
| 4 | Tests present, green, wired via `test:` (n/a for registry-pointers → full marks if docs verifiable) | 2.0 |
| 5 | Error handling: no silent failure modes | 1.5 |
| 6 | Agnosticism: no undeclared agent hardcoding | 1.5 |
| 7 | Privacy classification correct; retention where data persists | 1.0 |
| 8 | Docs match actual behaviour | 0.5 |

## Upgrade playbook (for any model executing add-on improvements)

Work on ONE add-on at a time, in this order:

1. Read the add-on's `manifest.md`, `README.md`, and every script it ships.
2. Determine its type from the table above; list what the contract requires
   that is missing or wrong.
3. Fix in this order: (a) manifest fields & referenced-file existence,
   (b) README gaps (uninstall! troubleshooting!), (c) uninstall script if the
   type requires one, (d) loud error handling, (e) tests + `test:` field.
4. Never change the `id:` in any frontmatter. New `.md` files need frontmatter
   with an id from `bash scripts/uuid5-gen.sh "<vault-relative-path-no-ext>"`.
5. Verify after each fix: `bash scripts/checks/check-addons.sh <id>` then
   `bash scripts/addons.sh test <id>`; finish the add-on with
   `bash scripts/checks/doctor.sh --ci` (must stay green) before starting the next.
6. If a fix requires a judgement call the contract doesn't answer (privacy
   reclassification, support-matrix claims you cannot verify locally): stop
   and flag it for the owner instead of guessing.

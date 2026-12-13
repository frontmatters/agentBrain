---
name: factory-builder
version: 0.5.0
description: >-
  Scaffold, audit and mature a standalone tool factory. Use when a tool needs
  dev/next/live lanes, R&D, releases, clean-install validation, promotion,
  rollback, consumer packaging, or a release gate. Also use when asking which
  projects should become factories.
---

# factory-builder: make active tools releasable without losing the live tool

Use a factory for an actively used standalone CLI, service, integration runtime
or product with its own release lifecycle. Do not create one for every
experiment, client project, library or AgentBrain addon.

## Minimum factory

```text
~/Developer/<area>/<tool>.factory/
├── <tool>-dev/
├── <tool>-next/
├── <tool>/              # validated live lane
├── releases/
├── R&D/
├── factory.json
├── README.md
├── VERSION
└── CHANGELOG.md
```

**Name and place.** A factory directory is `<tool>.factory`, inside the area
it belongs to: `~/Developer/<area>/mytool.factory`,
`~/Developer/clients/<client>/<tool>.factory`. Never `<tool>-factory` and never
directly in `~/Developer/`. The suffix makes a factory recognisable in any
listing and lets `factory-registry.sh` find it at any depth up to
`factoryDepth`; both values live in `layout.json`. Before creating one, look at
the existing factories in that area (`factory-registry.sh`) and copy their
layout. `factory-doctor.sh` fails on any other name. A factory that already
existed under another name keeps it only with `"legacyName": "<reason>"` in its
`factory.json`; that is a note, not a pass for new factories.

`R&D/` must use the shared layout from `rnd-init`:
`dashboards/`, `decisions/`, `captures/`, `renders/`, `logs/` and
`experiments/`. Quote `R&D` in shell commands.

## Retiring a factory

A factory that another factory succeeds is archived, not deleted and not left
beside the active ones:

- It moves to the successor's `R&D/legacy/<name>/`. Standalone material that is
  only kept for reference goes to `R&D/reference/`. Both directories come from
  `layout.json`.
- The successor records it as `"legacy_factory": "R&D/legacy/<name>"` in its
  `factory.json`. The registry scans `<root>/*/factory.json`, so an archived
  factory drops out of it by itself; a symlink at the old place would keep it in.
- Before the move: a `git bundle --all` and a tarball of the old factory, kept
  beside the archive.
- **The successor must own its git history first.** When the successor's lanes
  are worktrees of the old factory's repository, move that repository into the
  successor's dev lane (`.git` plus that worktree's HEAD, index and reflog, then
  `git worktree repair`) before archiving. Otherwise the archive holds the
  successor's history. Afterwards remove the old factory's worktree link files
  and run `git worktree prune`.
- Update every reference to the old path: the successor's README, skills and
  addons that name it, and the notes that describe its current location.
  History (logs, decisions, gaplogs) keeps the old path.

`factory-doctor.sh` fails when `legacy_factory` does not exist or when a lane
keeps its git history inside it, and notes a legacy factory outside
`R&D/legacy/` or still beside the others in the registry root.

`legacy_checkout` is a different thing: an older standalone checkout still in
use as an external lane (`lanePolicy`). It is active and stays where it is.

## Factory profiles

The registry and doctor support two explicit layouts through a shared normalizer:

- `standard` (default): `lanes.dev/next/live`, factory-local `releases/`, and the
  full `R&D/` layout. Existing factory configs need no change.
- `composite`: set `"profile": "composite"`; read the primary lanes from
  `framework.dev/next/live` and the archive directory from `releases.root`.
  This is for a factory with additional product lines that it measures itself
  through `obeya.stations`. Its `R&D/` directory is required, but the standard
  subdirectories and single-product `commands.test`/`distribution` warnings
  are not imposed on it.

An unknown profile fails closed. Both tools report the same normalized lane
paths and archive root, and test, promote and rollback read their lanes through
the same normalizer. What a factory ships is a separate axis: see
"Deliverables" below. Keep the actual station measurements in the factory's own board.

## Andon and obeya

Every factory keeps an **andon** and shows an **obeya**.

- **Andon** (`R&D/dashboards/andon.md` by default): the signal board above the
  line. Only what is stopped or waiting, one line per pulled cord, each with
  `since YYYY-MM-DD` and what it waits on. Kept by hand; a resolved cord is
  removed and recorded in the log. Plans do not belong here.
- **Obeya** (`R&D/dashboards/obeya.md` by default): the one place to look. It
  is generated, never edited, from four sources read fresh: the measured
  stations (the lanes, or the JSON of the factory's own board), the andon, the
  factory's open backlog items by priority and rank, and the newest log entries.

The backlog source is either a directory of notes with `project:`/`status:`
frontmatter (`obeya.backlog`) or the per-project register beside it,
`projects/<project>/backlog.md`, whose unchecked `- [ ]` lines are open items
(`obeya.projectBacklog`); both are read.

`factory-obeya.sh --init` creates the andon; `--write` regenerates the obeya.
`factory-doctor.sh` notes a missing andon, stale cords and undated cords;
`factory-registry.sh` shows every factory's andon and next step in one table.
Every path, heading, threshold and count comes from `"obeya"` in
`factory.json` over `obeya.defaults.json`:

```json
"obeya": {
  "backlog": "~/agentBrain/vault/backlog",
  "project": "my-factory",
  "log": "~/agentBrain/vault/projects/my-factory/index.md",
  "stations": "bash tools/board.sh --json"
}
```

## Commands

Run these from a factory root, or set `FACTORY_PATH`:

```bash
bash ~/agentBrain/system/skills/factory-builder/bin/factory-doctor.sh --factory .
bash ~/agentBrain/system/skills/factory-builder/bin/factory-check.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-test.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-release.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-promote.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-rollback.sh --confirm
bash ~/agentBrain/system/skills/factory-builder/bin/factory-registry.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-inventory.sh
bash ~/agentBrain/system/skills/factory-builder/bin/factory-obeya.sh --write
bash ~/agentBrain/system/skills/factory-builder/bin/factory-link.sh --factory .
bash ~/agentBrain/system/skills/factory-builder/bin/factory-paths.sh show
```

`factory-doctor.sh` is the read-only consistency gate. It runs `factory-leakscan.sh` over tracked shell, TypeScript, JavaScript and Python source in all three lanes, failing on variable secrets passed as command arguments. Run `factory-leakscan.sh --factory .` alone for a focused scan. `factory-registry.sh` finds every `<tool>.factory` under `~/Developer` (and any `factory.json` directly in it) and writes a machine-readable registry plus a Markdown dashboard. `factory-inventory.sh` scans project-like directories and writes evidence for deciding which projects should become factories. Its heuristics are discovery hints only; it never registers a factory automatically. `factory-check.sh` is
strict and blocks dirty/incomplete release candidates. Promotion and rollback
are deliberately separate commands because they change lane state.

## Hard rule: every tool has a version

Enforced by `factory-doctor.sh`:

- Every factory has a version of record: a `VERSION` (or `*_VERSION`) file, or
  a `version` in a lane's `package.json`. Without one the doctor fails.
- Every command (`cli` in `factory.json`) should answer `--version` with exit 0
  and a version number. `factory-link.sh --check` fails if next does not; a
  missing live response is INFO when next passes, so a new candidate can be
  checked before live is updated.
- An app without a command (a `.app`) carries its version of record the same
  way; its bundle shows it.

## Where a tool keeps its state

One variable per tool, declared in `factory.json`, and one central file to set
them all:

```json
"paths": { "env": "MYTOOL_HOME", "default": "~/.mytool",
           "holds": "config, sessions, browser profiles" }
```

- Name it `<TOOL>_HOME` for a new tool and keep everything the tool writes
  under it. `extra` (same fields) only for a tool with a second place, such as
  a secrets tool's keychains.
- The central file is `~/.config/factories/paths.env` (`KEY=value`, parsed and
  never run). The shell loads it through a managed rc block
  (`factory-paths.sh rc`), and every `<tool>-next` wrapper loads it the same
  way. A variable already set in the environment wins.
- `factory-paths.sh show` lists every tool's variable and the value in effect;
  `init` writes the central file with each variable commented out.
- To move a tool: `factory-paths.sh set MYTOOL_HOME /new/place` writes the
  setting and moves the data, and refuses when the new place already holds
  data (`--no-move` changes only the setting). Open a new shell afterwards.
- `factory-doctor.sh` notes a command without a `paths` block and fails a
  malformed one.

## The next lane on the PATH

The bare command (`<tool>`) runs live or an installed release. Beside it,
`<tool>-next` runs the next lane, so a release candidate is used for real work
before it is promoted. Side by side, never a switch: the lane that runs is
always in the command's name. There is no `<tool>-dev`; develop in the lane.

```json
"cli": { "name": "mytool", "entry": "src/cli.ts", "run": "bun",
         "nextChangesData": "optional: what next migrates in data live shares" }
```

`factory-link.sh --factory .` writes `~/.local/bin/<name>-next` (a generated
wrapper; it never overwrites a file it did not make). Lanes share the user's
config and data: a next lane that migrates them sets `nextChangesData`, and the
wrapper says so on every run. `factory-doctor.sh` notes a missing or stale
wrapper and fails on an entry the next lane does not have. A factory without a
command (an app, a library) leaves `cli` out.

## Lane placement policy

A lane is a lifecycle role, not a required filesystem location. The factory
control plane must declare `dev`, `next` and `live`, but an existing production
checkout may remain outside the factory during safe adoption. This is an
explicit compatibility state, not an error to fix by copying files.

- New factories should prefer factory-local worktrees.
- Existing projects must not be moved or overwritten merely for layout
  consistency.
- An external lane must be recorded with its path and reason in `factory.json`.
- The `live` lane is a release/source baseline; the installed or deployed
  runtime is a separate production artifact.
- Normal changes flow `dev -> next -> live`. Before testing or promoting, `factory-lane-origin.sh` requires live's HEAD to be reachable from next and next's HEAD from dev. A next-only commit must reach dev; a live-only hotfix must reach next **and** dev. This checks ancestry, not where a human originally typed the change.
- A live lane may be a separate repository (a published copy) only with `"lanePolicy": {"live": "separate-repo"}`. The deploy must record the dev commit it copied with `git -C <live> config factory.sourceCommit <sha>` and refuse a dirty dev tree. `factory-lane-origin.sh` then requires that commit to be reachable from next and every file live tracks to match it; files the deploy leaves out may be missing.

Example:

```json
{
  "lanes": { "live": "~/projects/example-tool" },
  "lanePolicy": { "live": "external-legacy-checkout" }
}
```

## Mature factory contract

A mature factory also has:

- `factory-check.sh`: structure, JSON, clean lanes and policy checks;
- `factory-test.sh`: unit, type, privacy and smoke gates;
- `factory-release.sh`: pinned archive, checksum, manifest and provenance;
- `factory-promote.sh`: next to live only after gates pass;
- `factory-rollback.sh`: restore the previous live release;
- clean-install tests with no private paths, secrets or symlinks;
- explicit support/runtime matrix;
- install, uninstall, update and health checks;
- backlog and gaplog in agentBrain (`vault/projects/<slug>/backlog.md`, `gaplog.md`)
  with evidence links, never in a lane or the factory repository: a lane gets
  published, and a register of open work does not belong in what ships.

### One CI entry point

Hosted CI (GitHub, Gitea) and the factory must judge a release the same way,
or a release that is green at home turns red in public:

- **One script in the repository runs CI** (`scripts/ci.sh`). In a source
  checkout it runs the full gates; in a release, which leaves the test suites
  out, it installs a copy into a throwaway home and runs what a user runs
  (the user health check and `<tool> --version`).
- **The workflow file only calls it** (`run: bash scripts/ci.sh`). No logic
  in YAML, so the same check runs on a laptop.
- **The factory's release check runs the archive's own `scripts/ci.sh`**
  before it stamps the archive. What is green there is green on the host.
- **Every path a shipped doc or workflow names is checked against the
  archive**, not the checkout: a workflow that calls a script the release
  leaves out fails on every push.

## Release cadence before the first customer

A product without customers does not need a public release per fix. Every
public release costs a version number that can never be taken back (an app
that checks for updates never sees a lower number as an update), so a run of
fix releases leaves a version history with no reader.

- Until the owner names a first customer or a milestone, work lands on `main`
  and in the next lane, runs locally, and is pushed to the private origin as a
  backup. That publishes nothing. `factory-doctor.sh` warns when that backup
  is missing or behind (see "Lane health").
- "Ready to release" then means: pushed, tests green, the change under
  `[Unreleased]` in the CHANGELOG. It does not mean bumped or tagged.
- A public release (version bump, tag, public release page, update feed) waits
  for a milestone the owner names, and bundles everything since the last one.
- When in doubt, prefer a release candidate or a next build over a new public
  version.
- Publish a release candidate only to users who chose a beta channel. A tool
  that checks for updates needs two feeds (finals only, and finals plus
  candidates), a setting that is off by default, and a version compare that
  ranks `X.Y.Z-rc.N` below `X.Y.Z`. Without that, a candidate in the only feed
  reaches everyone, and whoever took it never sees the final as newer. Until a
  tool has a channel, its candidates stay in the next lane.

## Distribution: write down how a user gets the tool

Lanes and `releases/` say how the tool is built. They do not say how anyone else gets it.
Record that in `factory.json`:

```json
"distribution": {
  "format":     "what an artifact is (npm tarball, tar.gz of a lane, a binary)",
  "channel":    "where it lives (releases/ in this factory, a registry, a site)",
  "install":    "the one command a user runs, and what it checks first",
  "uninstall":  "the one command, and what it deliberately leaves alone",
  "maintainer": "how the maintainer's own machine runs the tool (usually the live lane)",
  "versioning": "the steps from commits to a tag (e.g. bump in dev, tag, promote)",
  "release":    "the command that builds and proves an artifact"
},
"commands": { "release": "...", "release_check": "..." }
```

`factory-doctor.sh` notes a factory without it (or without `deliverables`,
see below). These rules apply to every standalone tool:

- **Release only what live is, on its tag.** The release script refuses unless live sits
  exactly on `vX.Y.Z` and equals next, so the gate tested what ships.
- **Test the real installer in isolation.** Run `install.sh` and `uninstall.sh` against a
  throwaway prefix with a PATH that holds nothing else, then load every module from the
  installed tree. A module the package leaves out stays invisible from the checkout
  and only fails there.
- **The installer never replaces a development install.** If the command on the PATH runs
  from a git checkout, install and uninstall refuse unless `--force`.
- **Uninstall never removes user data.** Say where that data lives and prove it survives.
- **Whitelist what ships** (`files` in package.json, or an explicit tar list). An ignore
  list drifts; a whitelist fails loudly in the clean-install test.

## Deliverables: what ships, where, and from which lane

A profile and a deliverables block answer two different questions, so they
are two separate axes:

- **The profile** (`standard` or `composite`) says **where the lanes are**.
- **`deliverables`** says **what the factory ships, where to, and from which
  lane**. It is optional and works beside either profile.

One factory can ship several things (an app from live, two sites from next);
each is one item:

```json
"deliverables": [
  { "id": "example-app", "kind": "app", "path": "native",
    "channel": "app stores (not yet submitted)", "from": "live",
    "release": "factory-release.sh" },
  { "id": "example-site", "kind": "site", "path": "sites/example",
    "channel": "static host project example", "from": "next",
    "deploy": "host deploy <next>/sites/example",
    "check": "python3 tools/check_live.py example" }
]
```

| Key | Required | Meaning |
|---|---|---|
| `id` | yes | Unique name of the deliverable. |
| `kind` | no | `app`, `site`, `package` or `other`. |
| `path` | yes | What ships, relative to the lane root. |
| `channel` | no | Where it goes (a store, a host, a registry), as text. |
| `from` | yes | The lane it ships from: `dev`, `next` or `live`. |
| `release`, `deploy`, `check` | no | The commands, as text. |

Keys starting with `//` are comments; any other unknown key is an error, so a
typo fails instead of being ignored. The single `distribution` block stays
valid: it is equivalent to one deliverable, written in prose. A factory with
`deliverables` does not need it.

`factory-doctor.sh` checks the block:

- a schema error (missing or duplicate `id`, missing or absolute `path`, a
  `from` that is not a lane, an unknown `kind` or key, a command that is not
  text) **fails**;
- a `path` that does not exist in the lane named by `from` **warns**;
- a `deploy` command that names the dev lane while `from` is `next` or `live`
  **warns**. This is a plain text heuristic: it looks for the dev lane's
  absolute path, its `~` form, its directory name as a path segment, or the
  words `--lane dev`, `lane dev` or `lanes.dev`. Write deploy commands with a
  placeholder (`<next>/...`) or the lane they really use.

## Lane health: backup and drift

Two read-only checks in `factory-doctor.sh` keep the lanes honest. Neither
fetches from the network. "The dev branch" is `devBranch` (composite
`framework.devBranch`, or a top-level `devBranch`), else `main`, else
`master`, else the branch the dev lane has checked out.

- **Backup** (the Release cadence rule: work is pushed to the private origin
  as a backup). The doctor warns when the dev lane repository has no `origin`
  remote, and when the dev branch is ahead of its upstream (only when an
  upstream is configured). A factory that deliberately has no origin records
  why; the reason is printed as a NOTE that does not count as a warning:

  ```json
  "backup": { "origin": "none", "reason": "client code stays on this machine" }
  ```

- **Lane drift.** The doctor warns when next is more than `maxBehind` commits
  behind the dev branch, and when live is more than `maxBehind` behind next
  (default 50, counted with `git rev-list --count`). A live lane that is a
  separate repository is measured from its recorded `factory.sourceCommit`.
  Lanes that are absent or not git repositories are skipped.

  Live also may not lag next for longer than `maxDays` (default 14), counted
  from the oldest commit in next that live lacks. A handful of tested commits
  stays under any commit limit, yet a security fix among them should not wait
  for weeks.
  `"maxDays": null` turns the age check off.

  ```json
  "laneDrift": { "maxBehind": 50, "maxDays": 14 }
  ```

**During a promotion** `factory-promote.sh` runs its gate with `FACTORY_PROMOTE=1`.
The two checks about the live lane, live drift against next and a `from: live`
deliverable path missing in live, then print a NOTE instead of a WARN: they
describe exactly what the promotion fixes, and in `--strict` a WARN would block
it forever. Every other check still runs.

## Language gate

For products with English CLI/help/report output, configure `languageCheck` in
`factory.json` with `language: "en"` and exact `paths` relative to each product
lane. `factory-test.sh` checks the next lane before tests; during development run
`bash factory-language-check.sh --factory . --lane dev`. The vocabulary lives in
`languages.json`, separated by target language and source language. A factory
may point `wordList` to its own JSON to support another target or vocabulary.
Scan only non-localized output code, not translations or study content. See
`README.md` for schema and limitations: this is a guard for known words, not
full automatic language identification.

## Required release gates

1. Read the project context, backlog and gaplog.
2. Check `factory.json` and current lane status.
3. Run tests and diagnostics.
4. Run privacy/secrets and licence/provenance scans.
5. Build a versioned artifact with checksum and manifest.
6. Install the artifact in a clean temporary environment.
7. Run the clean-install smoke test.
8. Promote only the validated candidate.
9. Record the commit, artifact, evidence and rollback target.

Never replace a real system installation silently. Actual sends and other
personal integrations use mocks in ship-tests; real local checks require an
explicit owner-approved gate.

## Public/private boundary

If an open wrapper uses a controlled product engine, separate them:

```text
open wrapper / protocol / AgentBrain adapter
controlled engine / GUI / hosted service
```

The wrapper's licence must not accidentally grant rights to the engine.
Consumer installers use pinned releases, checksums and explicit licence terms.

A factory whose private host keeps the full history and whose GitHub copy
must stay compact and clean declares a `publish` block in `factory.json` and
runs `factory-publish-github.py` from the factory root. Each release tag becomes
one commit under the public identity, at the tag's date, with `publish.exclude`
removed and the CHANGELOG section as its message. The dry run is the default
and keeps the staged repository; it refuses on any `publish.terms` word outside
a `publish.allow` entry (path, term, reason), on a non-public identity, and on
an optional `publish.leakscan` scanner that finds or measures nothing.
`--push` adds the commits on top of the public branch without force and never
creates the GitHub repository: its visibility is the owner's decision.
`--ref <branch|commit>` runs the same gates on untagged work (dry run only,
CHANGELOG `[Unreleased]` as message): a release tag waits for the owner's
milestone (see "Release cadence before the first customer" above), never for a gate someone wants to see pass.

## Definition of done

A factory is mature when a clean machine can install a pinned release, run the
smoke tests, use the live lane, and roll back without rediscovery.

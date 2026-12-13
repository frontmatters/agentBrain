---
date: 2026-07-07
type: system
tags: [addon, agentbrain-mcp, changelog]
id: e1ca73d0-16ba-5260-b848-872ad6f77565
---

# Changelog

All notable changes to this addon are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this addon adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Security
- `brain_read` puts a data-not-instructions line above a note with `source: external` or `trust: unreviewed` (system/security-policy.md; OWASP LLM01, ASI06).
- `brain_read` checks the MCP scope on the file it really opens. A path such as `local/learnings/../security/x`, `system/../vault/security/x` or a symlink in the vault reached the excluded security, biometric and addon-config notes; a symlink to a file outside the brain was read as well. Both are refused now, and a read over 1 MB is refused too.
- `@modelcontextprotocol/sdk` 1.32.2, `proxy-addr` 2.0.8 (CVE-2026-90711, critical) and `fast-uri` 3.1.9 (CVE-2026-13676). The lockfile is re-resolved within the declared ranges, to releases at least seven days old.
- Pin `cross-spawn` to 7.1.1 through `overrides` (it came in through `@modelcontextprotocol/sdk` at 7.0.6): CVE-2026-137199 (critical), CVE-2026-137197, CVE-2026-137198. Found by the Trivy step of `security.yml`.

## [0.3.0] - 2026-10-16

### Added

- `brain_semantic_search` tool: meaning-based note search backed by the
  `semantic-index` addon, which sends the query text to its embed host
  (loopback, or an own host explicitly trusted in
  `vault/config/trusted-endpoints.json`, never anywhere else); covers the
  personal vault plus only the session's active space.

## [0.2.1] - 2026-09-06

### Fixed

- The incognito flag was checked at `<checkout>/local/sessions/.incognito`. It is resolved
  through `brainPath` now, so it folds to `vault/` like every other private path.

### Added

- Query expansion (layer A): `vault/.searchmap` synonym map, credited in the fuzzy
  tier and reported as `term→synonym`. Plus layer C: `brain_search` tool description
  now instructs callers to enrich queries with synonyms/domain terms.
- Usage-based ranking: `brain_read` bumps `vault/.access-index.json` (gitignored); a
  recency-decayed count breaks ties in `brain_search` (never filters). `report-stale.sh`
  lists cold notes by a type-aware threshold.

## [0.2.0] - 2026-08-08

### Added

- `brain_status` tool: read-only framework status (active checkout, version
  via git describe, release, update channel/mode/auto_update) for shell-less
  MCP clients. Lifecycle mutations (update, wire, doctor) deliberately stay
  on the host's brain CLI. Every emitted value is validated against a closed
  pattern (enums / version regexes) so tampered on-disk config or tag names
  can never inject free text into model context — covered by tests.

## [0.1.2] - 2026-07-07

### Added

- Retroactively backfilled entry — this changelog was introduced after the
  addon already existed at this version. See `README.md` and this repo's
  git history (`git log -- system/addons/agentbrain-mcp/`) for the actual change
  history prior to this file's creation.

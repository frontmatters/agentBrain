---
date: 2026-06-10
type: system
tags: [addon, git-email-guard, changelog]
id: 04dff36a-909d-508b-8658-2e074c6cd9a5
---

# Changelog

All notable changes to this addon are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this addon adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.4] - 2026-12-12

### Changed

- The `.gitemail-allowed` example in the README shows a correctly commented-out entry.

## [0.1.3] - 2026-12-12

### Changed

- Documentation edits.

## [0.1.2] - 2026-09-11

### Changed

- Documentation edits.

## [0.1.1] - 2026-07-26

### Added

- `CHANGELOG.md`, following the Keep a Changelog format with SemVer.

## [0.1.0] - 2026-06-10

### Added

- Pre-commit hook that blocks commits when `git config user.email` is not in
  the repo's `.gitemail-allowed` list (or `$GIT_EMAIL_ALLOWED`), with an
  installer, an uninstaller and a `GIT_EMAIL_GUARD=skip` bypass.

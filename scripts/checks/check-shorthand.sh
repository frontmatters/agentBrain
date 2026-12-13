#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-shorthand.sh — doctor drift-guard for the shorthand addon.
#
# Invariant (only when the addon is enabled): the generated targets — the glossary
# note (vault/preferences/personal/shorthand.md) and the ~/.zshrc alias block — must
# match a fresh `apply` of the merged system+local sources. Catches "edited a source
# but forgot to run apply". Mirrors check-skill-links' enabled-gated style.
#
# Delegates to `shorthand check`, which does the enabled-gate + the comparison and
# exits 1 on drift. Absent addon / no bun → skip (PASS), so this is safe everywhere.
set -euo pipefail

# Tools (npm/node/bun) live in user-scoped installs — load them before probing.
# shellcheck disable=SC1091
TOOLPATHS_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib" && pwd)"
# shellcheck disable=SC1091
. "$TOOLPATHS_DIR/_toolpaths.sh"
# shellcheck disable=SC1091
. "$TOOLPATHS_DIR/addons-path.sh"

BIN="$(addon_dir shorthand)/bin/shorthand"

[ -x "$BIN" ] || { echo "check-shorthand: addon not present — skip (PASS)"; exit 0; }
command -v bun >/dev/null 2>&1 || { echo "check-shorthand: bun not on PATH — skip (PASS)"; exit 0; }

exec bun "$BIN" check

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# is-incognito.sh — single source of truth for "is this session incognito?".
# Exit 0 if incognito mode is active (flag file present), 1 otherwise.
#
# The flag lives in the ACTIVE vault so it flips with `brain use dev|live`:
#   <vault>/sessions/.incognito      (brain-relative id: local/sessions/.incognito)
# This path is the CANONICAL definition. The agentbrain-mcp server mirrors it in
# src/write.ts (INCOGNITO_FLAG, spelled as the brain-relative id) for its own write
# guard — keep both in sync.
#
# Resolution is shared with every other Bash consumer through vault.sh.
# Robust by construction: never errors out, only ever reports 0/1.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd 2>/dev/null)" || exit 1
BRAIN_ROOT="${AGENTBRAIN_DIR:-$(cd "$HERE/../../.." && pwd)}"
# vault.sh from the brain root, else from this script's own checkout (it reads
# AGENTBRAIN_DIR too, so it resolves the same vault). A root without scripts/lib
# (a test fixture) must not make the probe answer "off": that would fail open.
VAULT_LIB="$BRAIN_ROOT/scripts/lib/vault.sh"
[ -f "$VAULT_LIB" ] || VAULT_LIB="$HERE/../../../scripts/lib/vault.sh"
if [ -f "$VAULT_LIB" ]; then
	# shellcheck source=scripts/lib/vault.sh
	. "$VAULT_LIB"
else
	VAULT_DIR="${AGENTBRAIN_VAULT:-${AGENTBRAIN_VAULT_DIR:-${AGENTBRAIN_LOCAL_DIR:-$BRAIN_ROOT/vault}}}"
fi

[ -f "$VAULT_DIR/sessions/.incognito" ] && exit 0
exit 1

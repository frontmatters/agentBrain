#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# addons-path.sh — where an addon's directory is, at runtime.
#
# Two roots, the same two addons.sh has always used: the registry (bundled,
# system/addons) and the state (installed or self-made, <vault>/addons). For
# one id the state copy wins: it is the user's installed version, and a
# framework update can never clobber it. A factory checkout of addon source
# (<factory>/addons/<id>) is NOT a runtime root: discovery there belongs to the
# factory tools, never to what runs.
#
# Overrides, in this order, exactly as addons.sh reads them:
#   ADDONS_REGISTRY   bundled root (tests point it at a fixture)
#   ADDONS_STATE      state root   (tests; sandbox-run.sh)
#   VAULT_DIR         the resolver's answer, from scripts/lib/vault.sh
#
# Usage:  . "$ROOT/scripts/lib/addons-path.sh"
#         dir="$(addon_dir event-bus)"        # callers test -f/-x what they need
#         m="$(manifest_path event-bus)"
# Pure functions, nothing exported, bash 3.2 safe. A caller that has not
# sourced vault.sh gets VAULT_DIR resolved here once, from this file's checkout.
# shellcheck disable=SC2148  # sourced library

# An inherited VAULT_DIR is trusted, not re-resolved: addons.sh hands VAULT_DIR
# to every install/test step on purpose (run_install_cmd), so an addon script
# sourcing this lib must see the same vault its runner already decided on.
# scripts/lib/skills.sh guards on `declare -F vault_dir` instead because it is
# only ever sourced by setup scripts that resolved the vault themselves.
if [ -z "${VAULT_DIR:-}" ]; then
	# shellcheck source=vault.sh
	. "$(dirname "${BASH_SOURCE[0]}")/vault.sh"
fi

# Resolved once, at load time, from where this file sits — not re-read on
# every call. `addon_dir` is often called after a caller has cd'd elsewhere;
# re-running `cd -P "$(dirname "${BASH_SOURCE[0]}")/../.."` at that point can
# fail silently on a relative BASH_SOURCE and leave the registry path rooted
# at "/system/addons/<id>". CDPATH is cleared so `cd` never prints a match.
# shellcheck disable=SC1007  # CDPATH= clears CDPATH for this one cd, not a typo
_ADDONS_PATH_ROOT="$(CDPATH= cd -P "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"

addons_registry_root() { printf '%s' "${ADDONS_REGISTRY:-$_ADDONS_PATH_ROOT/system/addons}"; }
addons_state_root()    { printf '%s' "${ADDONS_STATE:-$VAULT_DIR/addons}"; }

# manifest_path <id>: the state copy's manifest when it exists, else the
# bundled one (which may not exist either; callers test -f). Rejects an id
# that doesn't look like a single path component: an empty id or a
# traversing one ("../../scripts") would otherwise name the whole registry.
manifest_path() {
	case "$1" in
		[A-Za-z0-9]*) ;;
		*) return 1 ;;
	esac
	case "$1" in
		*[!A-Za-z0-9._-]*) return 1 ;;
	esac
	local state; state="$(addons_state_root)"
	if [ -f "$state/$1/manifest.md" ]; then
		printf '%s/%s/manifest.md' "$state" "$1"
	else
		printf '%s/%s/manifest.md' "$(addons_registry_root)" "$1"
	fi
}

# addon_dir <id>: the directory that manifest lives in.
addon_dir() {
	local m; m="$(manifest_path "$1")" || return 1
	dirname "$m"
}

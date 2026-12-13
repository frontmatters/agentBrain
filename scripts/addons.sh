#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# agentBrain add-ons layer — one entry point for opt-in, agent-agnostic tools.
# Usage:
#   bash scripts/addons.sh status            # list add-ons + state
#   bash scripts/addons.sh install <id>      # detect→privacy→install→enable→configure→check→opt-in schedule
#   bash scripts/addons.sh uninstall <id>    # addon uninstall.sh + launchd teardown + disable
#   bash scripts/addons.sh enable <id>       # enable only (touch file)
#   bash scripts/addons.sh disable <id>      # remove enable touch file + uninstall schedule
#   bash scripts/addons.sh configure <id>    # open user config file in $EDITOR
#   bash scripts/addons.sh onboard <id>      # run an addon's interactive onboarding step
#   bash scripts/addons.sh check [<id>]      # runtime health of enabled add-ons
#   bash scripts/addons.sh test [<id>]       # validate manifest + health, per add-on or all
#   bash scripts/addons.sh clients [--write] # render/refresh the client capability matrix (clients.md)
#   bash scripts/addons.sh search [term]                  # merged view: bundled + local + registries
#   bash scripts/addons.sh install <registry>/<id>        # pin a specific registry (dupe override)
#   bash scripts/addons.sh update <id>                    # fetch newer version from registries (explicit)
#   bash scripts/addons.sh new <id> [name]                # scaffold own addon into vault/addons/<id>/
#   bash scripts/addons.sh promote <id> [--dry-run] [--allow-experimental]
#                                                         # move a vault addon into system/addons (2 uses if experimental)
#   bash scripts/addons.sh registry list|add <n> <url>|remove <n>   # manage registries (default built-in)
#   bash scripts/addons.sh registry add <n> <url> --token-from keychain:<service>|env:<VAR>
#                                                         # a private registry; only the reference is stored
#   bash scripts/addons.sh registry default [<url> [--token-from <ref>]|reset]  # per-machine default registry
#   bash scripts/addons.sh status --remote                # adds UPDATE column (fetches indexes)
# Env: ADDONS_REGISTRY, ADDONS_STATE (override roots, used by tests),
#      ADDONS_DRY_RUN=1 (echo install cmd), ADDONS_ASSUME_YES=1 (non-TTY enable),
#      ADDONS_PURGE=1 (uninstall also removes vault/addons/<id>/ config dir),
#      ADDONS_REGISTRIES_FILE, ADDONS_DEFAULT_URL, ADDONS_DEFAULT_TOKEN_FROM,
#      ADDONS_FETCH_TIMEOUT.
set -euo pipefail
# shellcheck disable=SC1091
. "$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)/installer/prompt-helper.sh"


ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)"
# The vault (enabled-state, vault-installed add-ons, registries, default-url) is
# NOT assumed to sit at <checkout>/vault: a worktree has no vault/, and a vault
# may live outside the checkout. It comes from the resolver, as in
# check-skill-links.sh (AGENTBRAIN_VAULT first, then <checkout>/vault), so what
# `enable` writes is what the check reads. ADDONS_STATE overrides the state dir.
# shellcheck source=scripts/lib/vault.sh
. "$ROOT_DIR/scripts/lib/vault.sh"
cd "$ROOT_DIR"

# shellcheck source=scripts/lib/platform.sh
. "$ROOT_DIR/scripts/lib/platform.sh" 2>/dev/null || . "$(dirname "$0")/platform.sh"
# shellcheck source=scripts/lib/capability-install.sh
. "$ROOT_DIR/scripts/lib/capability-install.sh" 2>/dev/null || . "$(dirname "$0")/../lib/capability-install.sh"
# shellcheck source=scripts/lib/addons-path.sh
. "$ROOT_DIR/scripts/lib/addons-path.sh"

REGISTRY="${ADDONS_REGISTRY:-system/addons}"
STATE="${ADDONS_STATE:-$VAULT_DIR/addons}"
# Default author for addons without an explicit `author:` — the vault maintainer,
# read from brain.json (never hardcoded, so a rebrand/other owner is one config edit).
brain_maintainer() {
	python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("maintainer") or "unknown")' \
		"$ROOT_DIR/brain.json" 2>/dev/null || echo unknown
}
DEFAULT_MAINTAINER="$(brain_maintainer)"
REGISTRIES_FILE="${ADDONS_REGISTRIES_FILE:-$VAULT_DIR/addons/registries.json}"
DEFAULT_REGISTRY_NAME="default"
# Which registry is "default" on THIS machine. Precedence:
#   1. ADDONS_DEFAULT_URL env (one-shot override)
#   2. vault/addons/default-url (per-machine preference; never shipped — the
#      vault is excluded from releases, so this never changes the default for others)
#   3. the baked-in public GitHub default (what ships to everyone)
# Devs point this at their Gitea registry; the shipped default stays GitHub.
DEFAULT_URL_FILE="${ADDONS_DEFAULT_URL_FILE:-$VAULT_DIR/addons/default-url}"
BAKED_DEFAULT_URL="https://raw.githubusercontent.com/frontmatters/agentbrain-registry/main/index.json"
# A private default registry names where its token lives (keychain:<service> or
# env:<VAR>), never the token. Stored beside default-url; the env wins.
DEFAULT_TOKEN_FROM_FILE="${ADDONS_DEFAULT_TOKEN_FROM_FILE:-$VAULT_DIR/addons/default-token-from}"
if [ -n "${ADDONS_DEFAULT_TOKEN_FROM:-}" ]; then
	DEFAULT_TOKEN_FROM="$ADDONS_DEFAULT_TOKEN_FROM"
elif [ -s "$DEFAULT_TOKEN_FROM_FILE" ]; then
	DEFAULT_TOKEN_FROM="$(tr -d '[:space:]' <"$DEFAULT_TOKEN_FROM_FILE")"
else
	DEFAULT_TOKEN_FROM=""
fi
if [ -n "${ADDONS_DEFAULT_URL:-}" ]; then
	DEFAULT_REGISTRY_URL="$ADDONS_DEFAULT_URL"
elif [ -s "$DEFAULT_URL_FILE" ]; then
	DEFAULT_REGISTRY_URL="$(tr -d '[:space:]' <"$DEFAULT_URL_FILE")"
else
	DEFAULT_REGISTRY_URL="$BAKED_DEFAULT_URL"
fi
# Used by registry_candidates/search/install for TSV field splitting.
# shellcheck disable=SC2034
TAB="$(printf '\t')"

# Read a top-level frontmatter scalar from a manifest.
_field() {
	awk -v key="$2" '
		/^---[[:space:]]*$/ { fm++; next }
		fm==1 && $0 ~ "^"key":" {
			sub("^"key":[[:space:]]*", ""); sub(/[[:space:]]*#.*$/, ""); print; exit
		}
	' "$1"
}

# Read support level for a client (full|rules|none|unknown).
_support() {
	local lvl
	lvl=$(awk -v c="$2" '
		/^---[[:space:]]*$/ { fm++; next }
		fm==1 && /^support:[[:space:]]*$/ { insup=1; next }
		fm==1 && insup && /^[^[:space:]]/ { insup=0 }
		fm==1 && insup && $0 ~ "^[[:space:]]+"c":" {
			sub("^[[:space:]]+"c":[[:space:]]*",""); sub(/[[:space:]]*#.*$/,""); print; exit
		}
	' "$1")
	echo "${lvl:-unknown}"
}

# Read a frontmatter list field. Supports inline ([a, b]) and block (- a) YAML.
# Prints items space-separated on one line.
_list() {
	awk -v key="$2" '
		/^---[[:space:]]*$/ { fm++; next }
		fm==1 && $0 ~ "^"key":[[:space:]]*\\[" {
			line=$0; sub("^"key":[[:space:]]*\\[","",line); sub("\\].*$","",line);
			gsub(/[[:space:]]/,"",line); gsub(/,/," ",line); print line; exit
		}
		fm==1 && $0 ~ "^"key":[[:space:]]*$" { inblk=1; next }
		fm==1 && inblk && /^[[:space:]]*-[[:space:]]/ {
			sub(/^[[:space:]]*-[[:space:]]*/,""); sub(/[[:space:]]*#.*$/,""); out=(out==""?$0:out" "$0); next
		}
		fm==1 && inblk && /^[^[:space:]-]/ { inblk=0 }
		END { if (out != "") print out }
	' "$1"
}

is_enabled() { [ -f "$STATE/$1/enabled" ]; }

# ---- dual-root discovery ----
# Bundled addons live in $REGISTRY (system/addons); user-installed/downloaded
# and self-made addons live in $STATE (vault/addons). A directory is an addon
# iff it contains a manifest.md. For the same id the local copy wins: it is
# the user's installed version, and a framework update can never clobber it.

# Source label for an id: local | bundled.
addon_source() {
	if [ -f "$STATE/$1/manifest.md" ]; then echo local; else echo bundled; fi
}

# Bare hex SHA-256 of a file. Portable: shasum (always on macOS) or sha256sum
# (the GNU coreutils name, common on Linux). Errors loudly if neither exists.
sha256_hex() {
	if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
	elif command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
	else echo "no sha256 tool (need shasum or sha256sum)" >&2; return 1; fi
}

# Emit every addon id exactly once (local overrides bundled), skipping _template.
all_addon_ids() {
	local m
	for m in "$STATE"/*/manifest.md "$REGISTRY"/*/manifest.md; do
		[ -f "$m" ] || continue
		basename "$(dirname "$m")"
	done | grep -v '^_template$' | sort -u
}

require_addon() {
	local id="$1"
	if [ ! -f "$(manifest_path "$id")" ]; then
		echo "Unknown add-on: $id (no $(manifest_path "$id"))" >&2
		return 1
	fi
}

# Plain status is offline by design (no network on every call). --remote
# additionally fetches all registry indexes once and fills the UPDATE column.
# Extract a subfield of the nested `deprecated:` block from a manifest/SKILL.md.
_dep_sub() { awk -v k="$2" '/^---[[:space:]]*$/{fm++;next} fm==1&&/^deprecated:[[:space:]]*$/{s=1;next} fm==1&&s&&/^[^[:space:]]/{s=0} fm==1&&s&&$0 ~ "^[[:space:]]+"k":"{sub("^[[:space:]]+"k":[[:space:]]*","");sub(/[[:space:]]*#.*$/,"");gsub(/"/,"");print;exit}' "$1"; }

cmd_status() {
	local remote=0 cands=""
	[ "${1:-}" = "--remote" ] && remote=1
	if [ "$remote" -eq 1 ]; then
		need_jq || return 1
		cands="$(registry_candidates "")"
	fi
	local id m name state ver src upd best bver breg auth
	if [ "$remote" -eq 1 ]; then
		printf '%-22s %-9s %-10s %-8s %-16s %-22s %s\n' "ID" "VERSION" "STATE" "SOURCE" "AUTHOR" "UPDATE" "NAME"
	else
		printf '%-22s %-9s %-10s %-8s %-16s %s\n' "ID" "VERSION" "STATE" "SOURCE" "AUTHOR" "NAME"
	fi
	for id in $(all_addon_ids); do
		m="$(manifest_path "$id")"
		if [ -z "$(_field "$m" id)" ]; then
			echo "WARN: malformed manifest: $m — run scripts/checks/check-addons.sh" >&2
			continue
		fi
		name="$(_field "$m" name)"
		ver="$(_field "$m" version)"
		src="$(addon_source "$id")"
		# Attribution: an explicit `author:` in the manifest, else the first-party
		# default. Community/adopted addons stamp their own author; ours don't need to.
		auth="$(_field "$m" author)"; [ -n "$auth" ] || auth="$DEFAULT_MAINTAINER"
		if is_enabled "$id"; then state="enabled"; else state="available"; fi
		if [ "$remote" -eq 1 ]; then
			upd="-"
			best="$(printf '%s\n' "$cands" | awk -F'\t' -v i="$id" '$2 == i' | sort -t"$TAB" -k3,3V | tail -1)"
			if [ -n "$best" ]; then
				bver="$(printf '%s' "$best" | cut -f3)"
				breg="$(printf '%s' "$best" | cut -f1)"
				if [ -n "$ver" ] && [ "$(printf '%s\n%s\n' "$ver" "$bver" | sort -V | tail -1)" != "$ver" ]; then
					upd="$bver ($breg)"
				fi
			fi
			printf '%-22s %-9s %-10s %-8s %-16s %-22s %s\n' "$id" "${ver:--}" "$state" "$src" "$auth" "$upd" "$name"
		else
			printf '%-22s %-9s %-10s %-8s %-16s %s\n' "$id" "${ver:--}" "$state" "$src" "$auth" "$name"
		fi
		# Deprecation notice: renamed/replaced/retired addons surface a pointer here.
		if grep -qE "^deprecated:[[:space:]]*$" "$m"; then
			local dreason drepl drem
			dreason="$(_dep_sub "$m" reason)"; drepl="$(_dep_sub "$m" replaced_by)"; drem="$(_dep_sub "$m" remove_after)"
			if [ -n "$drepl" ]; then
				printf '    \342\232\240 deprecated (%s) \342\206\222 use %s%s\n' "$dreason" "$drepl" "${drem:+, removed after $drem}"
			else
				printf '    \342\232\240 deprecated (%s)%s \342\200\224 no replacement\n' "$dreason" "${drem:+, removed after $drem}"
			fi
		fi
	done
}

# Re-sync addon-provided skills into each detected agent's skills dir. An addon
# that ships a SKILL.md becomes a usable skill while enabled, and is unlinked on
# disable. Best-effort: never let a skill-sync hiccup fail enable/disable itself.
sync_addon_skills() {
	# Surface failures (broken symlink, permissions, disk full) instead of
	# hiding them — an enabled addon whose skill silently failed to link is a
	# trap. Never fail enable/disable itself over a sync hiccup, though.
	local err
	if ! err="$(ADDONS_STATE="$STATE" bash "$ROOT_DIR/scripts/setup/setup-skills.sh" sync-addons 2>&1 >/dev/null)"; then
		echo "WARN: addon skill sync had issues${err:+: $err}" >&2
	fi
}

cmd_enable() {
	local id="${1:?usage: enable <id>}"
	require_addon "$id" || return 1
	mkdir -p "$STATE/$id"
	: > "$STATE/$id/enabled"
	echo "Enabled $id"
	sync_addon_skills
	# Offer to install any missing declared runtimes for the just-enabled add-on.
	local _m _rtv _rt
	_m="$(manifest_path "$id")"
	_rtv="$(_field "$_m" runtime_requires)"
	for _rt in ${_rtv//,/ }; do
		offer_install "$_rt" || true   # soft: never block enable on a decline
	done
}

cmd_disable() {
	local id="${1:?usage: disable <id>}"
	require_addon "$id" || return 1
	rm -f "$STATE/$id/enabled"
	echo "Disabled $id"
	sync_addon_skills
	# If this addon had a scheduled job (launchd or systemd --user), tear it down too.
	if [ -f "$(manifest_path "$id" 2>/dev/null)" ] && has_schedule "$id" 2>/dev/null; then
		bash "$ROOT_DIR/scripts/setup/setup-addon-launchd.sh" uninstall "$id" 2>/dev/null || true
	fi
}

privacy_text() {
	case "$1" in
		local)
			echo "Nothing leaves your machine (incl. localhost services like Ollama/MCP)." ;;
		local-only)
			# Truthful about sync: scripts/sync/sync-vault.sh commits the whole vault
			# (git add -A) and has no per-addon exclusion, so this promises nothing it
			# does not do. Keeping an output out of a sync is the vault .gitignore's job.
			echo "Strict-local: the add-on sends nothing over the network and keeps its outputs on this machine, in your vault or its own local state. Vault sync (scripts/sync/sync-vault.sh) has no exclusion for them: if you push your vault to a remote, outputs inside it go along unless your vault .gitignore excludes them." ;;
		sends-docs)
			echo "Docs and images are sent to your configured LLM. Code is processed locally." ;;
		sends-all)
			echo "Docs, images AND code are sent to your configured LLM." ;;
		*)
			echo "Unknown privacy level: $1" ;;
	esac
}

# Returns 0 to proceed, 3 to abort. Honours ADDONS_ASSUME_YES and TTY.
cmd_privacy() {
	local id="${1:?usage: _privacy <id>}"
	require_addon "$id" || return 1
	local level; level="$(_field "$(manifest_path "$id")" privacy)"
	echo "privacy: $level"
	echo "  $(privacy_text "$level")"
	if [ "${ADDONS_ASSUME_YES:-0}" = "1" ]; then return 0; fi
	if [ ! -t 0 ]; then
		echo "Refusing to enable non-interactively. Re-run in a terminal or set ADDONS_ASSUME_YES=1." >&2
		return 3
	fi
	ab_prompt_confirm --default no "Enable $id?" && return 0
	echo "Aborted."; return 3
}

run_install_cmd() {
	local id="$1" cmd="$2"
	[ -n "$cmd" ] && [ "$cmd" != "none" ] || return 0
	# Downloaded/own addons live under vault/addons; their manifests reference
	# the canonical system/addons path — rewrite to the addon's real dir.
	local dir; dir="$(addon_dir "$id")"
	cmd="${cmd//system\/addons\/$id/$dir}"
	if [ "${ADDONS_DRY_RUN:-0}" = "1" ]; then
		echo "[dry-run] $cmd"
	else
		# VAULT_DIR: an install step that writes into the vault asks the resolver,
		# never a path relative to where the add-on happens to live.
		# ADDONS_LIFECYCLE_ID + ADDONS_STATE: the step knows addons.sh runs it
		# (and enables right after), and reads the same enabled-state; run on its
		# own, an installer can then say how to enable.
		# AGENTBRAIN_DIR: the brain this runner belongs to. An addon that lives
		# in its own repository cannot find scripts/lib by walking up.
		AGENTBRAIN_DIR="$ROOT_DIR" ADDONS_LIFECYCLE_ID="$id" ADDONS_STATE="$STATE" VAULT_DIR="$VAULT_DIR" bash -c "$cmd"
	fi
}

# Local/bundled install lifecycle (privacy gate → install cmd → enable → check).
# Run the install step for an addon's install_method. Idempotent by contract.
# Shared by first-install (install_local) and post-download update (cmd_update),
# so the two paths can never diverge on how an addon gets installed.
_run_install_step() {
	local id="$1"
	local m; m="$(manifest_path "$id")"
	local method; method="$(_field "$m" install_method)"
	local cmd; cmd="$(_field "$m" install)"
	# `install: none` is the documented way to say "nothing to run" (goal,
	# lottie-animator, web-interface-guidelines). It was executed as a command.
	[ "$cmd" = "none" ] && cmd=""
	case "$method" in
		self)
			if [ -n "$cmd" ]; then run_install_cmd "$id" "$cmd"; fi ;;
		ai-driven)
			echo "ai-driven install: open the per-client INSTALL.md and follow it:"
			echo "  $cmd" ;;
		config-entry)
			echo "config-entry install: enabling the addon IS the config entry (enable flag + skill link); no separate installer runs."
			if [ -n "$cmd" ]; then run_install_cmd "$id" "$cmd"; fi ;;
		*) echo "Unknown install_method: $method" >&2; return 1 ;;
	esac
}

install_local() {
	local id="$1"
	require_addon "$id" || return 1

	cmd_privacy "$id" || return $?      # privacy gate (may abort with 3)
	_run_install_step "$id" || return 1

	cmd_enable "$id"
	cmd_check "$id" || echo "Note: $id enabled but health check reported issues (see above)."

	# Schedule (opt-in): if manifest declares one, offer to install the launchd job.
	_schedule_install_prompt "$id"

	# Onboarding (opt-in): if manifest declares an onboard: step, offer to run it.
	_onboard_install_prompt "$id"
}

# Download a packaged addon zip, verify sha256, unpack into vault/addons/<id>/.
download_addon() {
	local id="$1" ver="$2" url="$3" sha="$4" reg="${5:-}"
	local tmp; tmp="$(mktemp -d)"
	local zip="$tmp/addon.zip"
	if ! registry_curl "$reg" "$url" -fsSL --max-time "${ADDONS_FETCH_TIMEOUT:-60}" -o "$zip" "$url"; then
		echo "Download failed: $url" >&2
		rm -rf "$tmp"; return 1
	fi
	local got; got="$(sha256_hex "$zip")"
	if [ "$got" != "$sha" ]; then
		echo "sha256 mismatch for $id ($url)" >&2
		echo "  expected: $sha" >&2
		echo "  got:      $got" >&2
		rm -rf "$tmp"; return 1
	fi
	# Zip-slip guard and extraction in one step, with python3's zipfile: reject any entry
	# with an absolute path or a `..` component BEFORE anything is written, so nothing
	# lands outside the temp dir. Not unzip(1): a fresh Linux install has none, and then
	# `unzip -Z1 | grep` lists nothing, so the guard would pass instead of failing
	# closed. Exit 3 = refused archive, anything else = unreadable.
	local _zrc=0
	python3 - "$zip" "$tmp" <<'PYZ' || _zrc=$?
import sys, zipfile
src, dest = sys.argv[1], sys.argv[2]
try:
    z = zipfile.ZipFile(src)
except (OSError, zipfile.BadZipFile) as e:
    print(f"unreadable archive: {e}", file=sys.stderr); sys.exit(2)
for n in z.namelist():
    parts = n.replace("\\", "/").split("/")
    if n.startswith("/") or n.startswith("\\") or ".." in parts or (len(n) > 1 and n[1] == ":"):
        sys.exit(3)
z.extractall(dest)
PYZ
	if [ "$_zrc" -eq 3 ]; then
		echo "Refusing $id archive: entry with absolute path or '..' component (zip-slip)" >&2
		rm -rf "$tmp"; return 1
	elif [ "$_zrc" -ne 0 ]; then
		echo "Could not read the $id archive ($url)" >&2
		rm -rf "$tmp"; return 1
	fi
	if [ ! -f "$tmp/$id/manifest.md" ]; then
		echo "Archive does not contain $id/manifest.md" >&2
		rm -rf "$tmp"; return 1
	fi
	mkdir -p "$STATE/$id"
	cp -R "$tmp/$id/." "$STATE/$id/"
	rm -rf "$tmp"
	_write_addon_tsconfig "$STATE/$id"
	echo "Unpacked $id $ver into $STATE/$id"
}

# A registry addon lives in vault/addons/<id>/, outside the framework tree, so
# "@agentbrain/lib/*" (shared code in system/lib, see system/addons/tsconfig.json
# for the bundled ones) must be resolved with an absolute path. Bun and tsc read
# this file; rendered on every install and update, never committed to the vault.
_write_addon_tsconfig() {
	local dir="$1" lib
	lib="$(cd -P "$(dirname "$REGISTRY")/lib" 2>/dev/null && pwd -P)" || return 0
	printf '{\n  "compilerOptions": {\n    "baseUrl": ".",\n    "paths": { "@agentbrain/lib/*": ["%s/*"] }\n  }\n}\n' "$lib" > "$dir/tsconfig.json"
}

# Resolve an id across registries and download it. Rules:
# newest version wins within one registry; the default registry wins over
# third-party for the same id (dependency-confusion guard); an explicit
# <registry>/<id> pin overrides everything.
install_from_registry() {
	local id="$1" pin="${2:-}"
	need_jq || return 1
	local cands
	cands="$(registry_candidates "$id")"
	if [ -n "$pin" ]; then
		cands="$(printf '%s\n' "$cands" | awk -F'\t' -v r="$pin" '$1 == r')"
	fi
	if [ -z "$cands" ]; then
		echo "Add-on '$id' not found${pin:+ in registry \"$pin\"} in any configured registry" >&2
		echo "  (addons.sh search $id / addons.sh registry list)" >&2
		return 1
	fi
	if [ -z "$pin" ] && printf '%s\n' "$cands" | \
			awk -F'\t' -v r="$DEFAULT_REGISTRY_NAME" '$1 == r { f = 1 } END { exit !f }'; then
		cands="$(printf '%s\n' "$cands" | awk -F'\t' -v r="$DEFAULT_REGISTRY_NAME" '$1 == r')"
	fi
	local chosen
	chosen="$(printf '%s\n' "$cands" | sort -t"$TAB" -k3,3V | tail -1)"
	local reg ver name url sha
	# registry_candidates emits 7 TSV fields (…url sha256 author); read all 7 so the
	# trailing author never slurps into $sha (a 6-var read made sha="<sha>\t<author>"
	# → a false "sha256 mismatch" on every registry install). The 7th (author) is
	# discarded into _.
	IFS="$TAB" read -r reg id ver name url sha _ <<EOF2
$chosen
EOF2
	echo "Installing $id $ver from registry '$reg'"
	download_addon "$id" "$ver" "$url" "$sha" "$reg"
}

# Explicitly fetch a newer version from the registries. Never automatic.
cmd_update() {
	local id="${1:?usage: update <id>}"
	need_jq || return 1
	require_addon "$id" || return 1
	local cur; cur="$(_field "$(manifest_path "$id")" version)"
	local cands
	cands="$(registry_candidates "$id")"
	[ -n "$cands" ] || { echo "No configured registry carries '$id'" >&2; return 1; }
	if printf '%s\n' "$cands" | awk -F'\t' -v r="$DEFAULT_REGISTRY_NAME" '$1 == r { f = 1 } END { exit !f }'; then
		cands="$(printf '%s\n' "$cands" | awk -F'\t' -v r="$DEFAULT_REGISTRY_NAME" '$1 == r')"
	fi
	local chosen reg ver name url sha
	chosen="$(printf '%s\n' "$cands" | sort -t"$TAB" -k3,3V | tail -1)"
	# 7 fields (…sha256 author) — read all 7 so author never slurps into $sha; the
	# trailing author is discarded into _.
	IFS="$TAB" read -r reg id ver name url sha _ <<EOF2
$chosen
EOF2
	if [ "$(printf '%s\n%s\n' "$cur" "$ver" | sort -V | tail -1)" = "$cur" ]; then
		echo "$id is up-to-date ($cur; registry '$reg' has $ver)"
		return 0
	fi
	echo "Updating $id $cur -> $ver (registry '$reg')"
	download_addon "$id" "$ver" "$url" "$sha" "$reg"
	# New files alone can leave install hooks/config stale and the skill links
	# pointing at the old version — re-run the new version's install step
	# (idempotent by contract) and restore enabled state (re-enable resyncs skills).
	local was_enabled=0
	if is_enabled "$id"; then was_enabled=1; fi
	_run_install_step "$id" || { echo "WARN: $id install step failed after update" >&2; return 1; }
	if [ "$was_enabled" = 1 ]; then cmd_enable "$id"; fi
	echo "Updated $id to $ver"
}

cmd_install() {
	local spec="${1:?usage: install <id> | install <registry>/<id>}"
	local pin="" id="$spec"
	case "$spec" in
		*/*) pin="${spec%%/*}"; id="${spec#*/}" ;;
	esac
	# Resolution order: local/bundled first; registries only when unknown here.
	# An explicit <registry>/<id> pin always goes to that registry.
	if [ -z "$pin" ] && [ -f "$(manifest_path "$id")" ]; then
		install_local "$id"
		return $?
	fi
	install_from_registry "$id" "$pin" || return $?
	install_local "$id"
}

# Returns 0 if manifest has a `schedule:` block, 1 otherwise.
has_schedule() {
	local m; m="$(manifest_path "$1")"
	grep -qE "^schedule:[[:space:]]*$" "$m"
}

# Prompt + (opt-in) install of the scheduled job for an addon with a `schedule:` block:
# a LaunchAgent on macOS, a systemd --user timer on Linux/WSL (setup-addon-launchd.sh
# does both). Idempotent: skips when no schedule, when the platform has no scheduler
# we can use (said explicitly, e.g. WSL without systemd), or when the user declines.
# Respects ADDONS_ASSUME_YES=1 for non-interactive flows (CI, scripts).
_schedule_install_prompt() {
	local id="$1"
	has_schedule "$id" || return 0
	case "$(uname -s)" in
		Darwin) ;;
		Linux)
			# shellcheck source=scripts/lib/systemd-user.sh
			. "$ROOT_DIR/scripts/lib/systemd-user.sh"
			sdu_scheduler_available || {
				sdu_unavailable_message "the $id schedule" >&2
				echo "  Later: bash scripts/setup/setup-addon-launchd.sh install $id" >&2
				return 0
			} ;;
		*) echo "$id has a schedule but $(uname -s) has no scheduler agentBrain uses — skipping" >&2; return 0 ;;
	esac
	local m; m="$(manifest_path "$id")"
	local cron
	cron=$(awk '
		/^---[[:space:]]*$/{fm++;next}
		fm==1 && /^schedule:[[:space:]]*$/{ins=1;next}
		fm==1 && ins && /^[^[:space:]]/{ins=0}
		fm==1 && ins && /^[[:space:]]+cron:/{
			sub(/.*cron:[[:space:]]*"?/,""); sub(/"[[:space:]]*$/,""); print; exit
		}' "$m")
	echo
	echo "$id declares a schedule (cron: '$cron')."
	local ans
	if [ "${ADDONS_ASSUME_YES:-0}" = "1" ]; then
		ans=y
	elif [ ! -t 0 ]; then
		echo "  Non-interactive shell — skipping. Install later with:" >&2
		echo "    bash scripts/setup/setup-addon-launchd.sh install $id" >&2
		return 0
	else
		ab_prompt_confirm --default no "Install the scheduled job now?" && ans=y || ans=n
	fi
	case "$ans" in
		y|Y|yes|YES)
			bash "$ROOT_DIR/scripts/setup/setup-addon-launchd.sh" install "$id"
			;;
		*)
			echo "  Skipped. Install later with:"
			echo "    bash scripts/setup/setup-addon-launchd.sh install $id"
			;;
	esac
}

# Returns 0 if manifest has an `onboard:` block, 1 otherwise.
has_onboard() {
	local m; m="$(manifest_path "$1")"
	grep -qE "^onboard:[[:space:]]*$" "$m"
}

# Read a scalar (run/requires/prompt) from the onboard: block.
_onboard_field() {
	local m="$1" key="$2"
	awk -v k="$key" '
		/^---[[:space:]]*$/{fm++;next}
		fm==1 && /^onboard:[[:space:]]*$/{o=1;next}
		fm==1 && o && /^[^[:space:]]/{o=0}
		fm==1 && o && $0 ~ "^[[:space:]]+"k":"{
			sub("^[[:space:]]+"k":[[:space:]]*",""); sub(/[[:space:]]*#.*$/,""); gsub(/"/,""); print; exit
		}' "$m"
}

# Offer to run an addon's onboarding step. Mirrors _schedule_install_prompt:
# declarative manifest hook + TTY-gated prompt + graceful skip with a run-later hint.
# Optional `requires:` gates the offer via platform_has (must be a known capability).
# Honours ADDONS_ASSUME_YES=1 for non-interactive flows.
_onboard_install_prompt() {
	local id="$1"
	has_onboard "$id" || return 0
	local m; m="$(manifest_path "$id")"
	local run req prompt
	run="$(_onboard_field "$m" run)"
	req="$(_onboard_field "$m" requires)"
	prompt="$(_onboard_field "$m" prompt)"
	[ -n "$run" ] || return 0
	if [ -n "$req" ]; then
		if [ ! -f "$ROOT_DIR/scripts/lib/platform.sh" ]; then
			echo "$id onboarding: cannot verify '$req' (platform.sh missing) — skipping. Run later: bash scripts/addons.sh onboard $id" >&2
			return 0
		fi
		# shellcheck source=/dev/null
		. "$ROOT_DIR/scripts/lib/platform.sh"
		if ! platform_has "$req"; then
			echo "$id onboarding needs '$req' (not available) — skipping. Run later: bash scripts/addons.sh onboard $id" >&2
			return 0
		fi
	fi
	echo
	echo "${prompt:-$id offers an onboarding step.}"
	local ans
	if [ "${ADDONS_ASSUME_YES:-0}" = "1" ]; then
		ans=y
	elif [ ! -t 0 ]; then
		echo "  Non-interactive shell — skipping. Run later with:" >&2
		echo "    bash scripts/addons.sh onboard $id" >&2
		return 0
	else
		ab_prompt_confirm --default no "Run it now?" && ans=y || ans=n
	fi
	case "$ans" in
		y|Y|yes|YES) run_install_cmd "$id" "$run" ;;
		*) echo "  Skipped. Run later with: bash scripts/addons.sh onboard $id" ;;
	esac
}

# Runtime health of one or all enabled add-ons. Returns 1 if any enabled add-on is broken.
cmd_check() {
	local only="${1:-}"
	local rc=0 m id cmd _id
	for _id in $(all_addon_ids); do
		m="$(manifest_path "$_id")"
		[ -f "$m" ] || continue
		id="$(_field "$m" id)"
		[ -n "$id" ] || id="$_id"
		[ -n "$only" ] && [ "$only" != "$id" ] && continue
		is_enabled "$id" || continue
		cmd="$(_field "$m" command)"
		if [ -z "$cmd" ]; then
			# ai-driven/plugin add-ons have no CLI binary to probe — nothing to fail on.
			echo "ok   $id (no CLI command to check; plugin/ai-driven add-on)"
		elif command -v "$cmd" >/dev/null 2>&1; then
			echo "ok   $id ($cmd found)"
		else
			echo "FAIL $id (command '$cmd' not found but add-on is enabled)" >&2
			rc=1
		fi
		# Soft dependency check: warn (never fail) when a declared `requires:` add-on
		# is not enabled. Static validity of the ids is enforced by check-addons.sh.
		local req_val req
		req_val="$(_field "$m" requires)"
		if [ -n "$req_val" ]; then
			for req in ${req_val//,/ }; do
				is_enabled "$req" || echo "warn $id requires '$req' (not enabled)" >&2
			done
		fi
		# Soft runtime check: warn when a declared runtime_requires capability is
		# not installed. Never fails (mirrors the requires: warn).
		local rt_val rt
		rt_val="$(_field "$m" runtime_requires)"
		if [ -n "$rt_val" ]; then
			for rt in ${rt_val//,/ }; do
				platform_has "$rt" || echo "warn $id needs runtime '$rt' (not installed)" >&2
			done
		fi
	done
	return $rc
}

# Run an add-on's own test suite (its manifest `test:` field) from the add-on dir.
# Skips (returns 0) when no `test:` field or when the suite runtime is unavailable.
# Returns the suite's exit code otherwise.
run_addon_suite() {
	local m="$1" id="$2"
	local suite runtime addon_dir
	suite="$(_field "$m" test)"
	[ -n "$suite" ] || return 0
	runtime="${suite%% *}"
	if ! command -v "$runtime" >/dev/null 2>&1; then
		echo "info $id: test suite present but '$runtime' not installed — skipping suite"
		return 0
	fi
	addon_dir="$(cd "$(dirname "$m")" && pwd -P)"   # absolute: the rewrite below must survive the cd
	# A manifest may spell the suite from the repo root (`bash system/addons/<id>/
	# tests/x.sh`, like install:) or from the add-on dir (`bash tests/x.sh`). The
	# suite runs from the add-on dir, so the root spelling is rewritten the way
	# run_install_cmd rewrites install:.
	suite="${suite//system\/addons\/$id/$addon_dir}"
	echo "-- running $id suite: $suite"
	if ( cd "$addon_dir" && AGENTBRAIN_DIR="$ROOT_DIR" bash -c "$suite" ); then
		echo "ok   $id: test suite passed"
		return 0
	else
		echo "FAIL $id: test suite failed" >&2
		return 1
	fi
}

# Test one add-on (or all): static manifest validation + runtime health.
# Static validation always runs. Runtime health runs when enabled; otherwise it is
# informational so a manifest can be validated without installing the tool.
cmd_test() {
	local only="${1:-}"
	local rc=0 m id cmd _id
	for _id in $(all_addon_ids); do
		m="$(manifest_path "$_id")"
		[ -f "$m" ] || continue
		id="$(_field "$m" id)"
		[ -n "$id" ] || id="$_id"
		[ -n "$only" ] && [ "$only" != "$id" ] && continue
		echo "== test $id =="
		# Validate against the addon's OWN registry root (system/addons or
		# vault/addons) so local/downloaded addons aren't silently skipped.
		if ADDONS_CHECK_REGISTRY="$(dirname "$(addon_dir "$_id")")" bash scripts/checks/check-addons.sh "$id"; then
			echo "ok   $id: manifest valid"
		else
			echo "FAIL $id: manifest invalid" >&2; rc=1
		fi
		cmd="$(_field "$m" command)"
		if is_enabled "$id"; then
			cmd_check "$id" || rc=1
		elif [ -z "$cmd" ]; then
			echo "info $id: ai-driven/plugin add-on, no CLI to probe — static validation only"
		elif command -v "$cmd" >/dev/null 2>&1; then
			echo "ok   $id: '$cmd' available (not enabled)"
		else
			echo "info $id: not enabled and '$cmd' not installed — static validation only"
		fi
		# Optional per-add-on test suite (`test:` field). Run it from the add-on dir
		# when the suite's runtime (first token of the command) is on PATH; otherwise
		# fall back to the static validation above.
		run_addon_suite "$m" "$id" || rc=1
	done
	[ "$rc" -eq 0 ] && echo "PASS" || echo "FAIL (see above)" >&2
	return $rc
}

# Run an addon's onboarding step directly (re-run, or first-run from the CLI).
cmd_onboard() {
	local id="${1:?usage: onboard <id>}"
	require_addon "$id" || return 1
	if ! has_onboard "$id"; then
		echo "$id has no onboard: step"
		return 0
	fi
	local m run; m="$(manifest_path "$id")"; run="$(_onboard_field "$m" run)"
	[ -n "$run" ] || { echo "$id onboard: block has no run: command" >&2; return 1; }
	run_install_cmd "$id" "$run"
}

# Open the user's config file for an addon in $EDITOR (fallback: vi).
# Convention: user config lives at vault/addons/<id>/, file name varies per addon
# (config.json, channels.json, etc.). We auto-detect; if multiple, prompt.
cmd_configure() {
	local id="${1:?usage: configure <id>}"
	require_addon "$id" || return 1
	local cfg_dir="$STATE/$id"
	if [ ! -d "$cfg_dir" ]; then
		echo "No config dir for $id at $cfg_dir — install the addon first" >&2
		return 1
	fi
	# Match common config file extensions; ignore dot-files like enabled/state,
	# plus by-name runtime artefacts (state/stats/cache/lock/log) that share the
	# .json extension with config but aren't user-editable.
	local files
	files=$(find "$cfg_dir" -maxdepth 1 -type f \
		\( -name "*.json" -o -name "*.yaml" -o -name "*.yml" \
		   -o -name "*.toml" -o -name "*.conf" -o -name "*.ini" \) \
		-not -name "state.*" -not -name "stats.*" \
		-not -name "*.lock" -not -name "*.log" -not -name "*.cache" \
		2>/dev/null)
	if [ -z "$files" ]; then
		echo "No config file found in $cfg_dir for $id" >&2
		echo "  (the addon may not have user config, or it lives elsewhere — see manifest)" >&2
		return 1
	fi
	local target
	local count
	count=$(printf "%s\n" "$files" | wc -l | tr -d ' ')
	if [ "$count" = "1" ]; then
		target="$files"
	else
		echo "Multiple config files for $id:"
		printf "%s\n" "$files" | nl
		if [ ! -t 0 ]; then
			echo "Non-interactive shell — specify file explicitly via \$EDITOR" >&2
			return 1
		fi
		_cfg_rows=(); while IFS= read -r _cfg_row; do [ -n "$_cfg_row" ] && _cfg_rows+=("$_cfg_row"); done <<< "$files"   # a read loop: bash 3.2 (macOS /bin/bash) has no array-from-lines builtin
		if ab_prompt_select --required "Which one to edit?" "${_cfg_rows[@]}"; then
			target="${_cfg_rows[$REPLY]}"
		else
			echo "Cancelled." >&2; return 1
		fi
	fi
	[ -f "$target" ] || { echo "Not a file: $target" >&2; return 1; }
	echo "Opening $target in ${EDITOR:-vi}…"
	"${EDITOR:-vi}" "$target"
}

# Generate the client capability matrix (clients.md) from all manifests' support:
# blocks. Columns are the canonical client set (kept in sync with check-addons.sh).
# Frontmatter of the existing clients.md is preserved verbatim (its `id:` is
# validated by a note-id hook and must never be regenerated). With --write the
# file is rewritten in place; otherwise the rendered content is printed (used by
# check-addons.sh as a drift check).
CLIENTS_FILE="$REGISTRY/clients.md"
# The client columns, in order, from the one list check-addons validates
# against. Declared rather than derived: a release ships a slim core, so columns
# derived from whatever manifests are present differ between a full checkout and
# a fresh install, and the shipped clients.md then reads as stale.
CLIENTS_COLS="$(grep -vE '^\s*(#|$)' "$ROOT_DIR/scripts/lib/clients.txt" | tr '\n' ' ')"

# Literal backticks in the printf format strings are intentional markdown.
# shellcheck disable=SC2016
cmd_clients() {
	local write=0
	[ "${1:-}" = "--write" ] && write=1
	local m id col lvl row
	# mktemp + trap: never leave a half-written matrix behind in the registry
	# (same pattern as scripts/checks/*; without it an aborted run strands .clients.gen.<pid>).
	# A RETURN trap would outlive this function (bash keeps it for the caller's
	# return, where a local would be unbound), so use a global + EXIT trap.
	CLIENTS_TMP="$(mktemp "$REGISTRY/.clients.gen.XXXXXX")"
	trap 'rm -f "${CLIENTS_TMP:-}"' EXIT
	# Preserve the existing frontmatter block (everything up to and incl. the
	# second '---'). The id field is hook-validated and must stay byte-identical.
	local front
	front="$(awk 'BEGIN{n=0} /^---[[:space:]]*$/{n++; print; if(n==2) exit; next} n>=1{print}' "$CLIENTS_FILE")"
	{
		printf '%s\n\n' "$front"
		printf '# Add-on Client Capability Matrix\n\n'
		printf "Support levels per client (from each add-on's \`manifest.md\` \`support:\` block).\n"
		printf "The \`os\` column is the platform axis (\`os:\` field); absent = \`any\` (cross-platform).\n\n"
		printf '> Generated by `bash scripts/addons.sh clients --write`. Do not edit by hand.\n\n'
		printf '| Add-on | os'
		for col in $CLIENTS_COLS; do printf ' | %s' "$col"; done
		printf ' |\n'
		printf '| --- | ---'
		for col in $CLIENTS_COLS; do printf ' | ---'; done
		printf ' |\n'
		for m in "$REGISTRY"/*/manifest.md; do
			[ -f "$m" ] || continue
			[ "$(basename "$(dirname "$m")")" = "_template" ] && continue
			# A private addon never ships publicly, so this public matrix does not
			# list it (check-addon-distribution rule 3); same output in a checkout
			# and in a release, which never contains it.
			grep -Eq '^distribution:[[:space:]]*private([[:space:]]|$)' "$m" && continue
			id="$(_field "$m" id)"
			[ -n "$id" ] || continue
			row="| $id"
			osv="$(_field "$m" os)"; [ -n "$osv" ] || osv="any"
			row="$row | $osv"
			for col in $CLIENTS_COLS; do
				lvl="$(_support "$m" "$col")"
				row="$row | $lvl"
			done
			printf '%s |\n' "$row"
		done | sort
		printf '\n'
		printf 'Legend: `full` = skill + hooks · `rules` = mention in rules/shared config ·\n'
		printf '`none` = unsupported · `unknown` = untested.\n\n'
		printf 'Devin Desktop and Cline have no skill mechanism, so they are always `rules`.\n'
	} > "$CLIENTS_TMP"

	if [ "$write" -eq 1 ]; then
		mv "$CLIENTS_TMP" "$CLIENTS_FILE"
		echo "Wrote $CLIENTS_FILE"
	else
		cat "$CLIENTS_TMP"
		rm -f "$CLIENTS_TMP"
	fi
}

# Fully uninstall an addon: run its own uninstall.sh (if present), tear down
# any launchd job, and remove the enabled marker. With ADDONS_PURGE=1 also
# removes the vault/addons/<id>/ config directory.
cmd_uninstall() {
	local id="${1:?usage: uninstall <id>}"
	require_addon "$id" || return 1

	local addon_dir; addon_dir="$(addon_dir "$id")"

	# Run the addon's own uninstall script if it exists.
	if [ -f "$addon_dir/uninstall.sh" ]; then
		echo "Running $id/uninstall.sh…"
		ADDONS_LIFECYCLE_ID="$id" ADDONS_STATE="$STATE" bash "$addon_dir/uninstall.sh" \
			|| echo "WARN: $id/uninstall.sh exited non-zero (continuing)" >&2
	fi

	# Tear down the scheduled job (launchd or systemd --user) when the addon declares one.
	if has_schedule "$id"; then
		bash "$ROOT_DIR/scripts/setup/setup-addon-launchd.sh" uninstall "$id" 2>/dev/null || true
	fi

	# Remove enabled marker, then unlink any skill this addon had installed
	# (true inverse of install/enable, which links it).
	rm -f "$STATE/$id/enabled"
	sync_addon_skills

	# With ADDONS_PURGE=1: also remove the entire local config directory.
	if [ "${ADDONS_PURGE:-0}" = "1" ] && [ -d "$STATE/$id" ]; then
		rm -rf "${STATE:?}/$id"
		echo "Purged $id config from $STATE/$id"
	fi

	echo "Uninstalled $id"
}

# The `experimental:` frontmatter block (the start of a lifecycle, as
# `deprecated:` is its end). Same parsing as skills/bin/skills and
# check-skill-experimental.sh: uses is a block list or a flow list.
# Frontmatter only: a YAML example in the body (docs) is not a block.
_exp_has() { awk '/^---[[:space:]]*$/{fm++; if(fm>1)exit; next} fm==1&&/^experimental:[[:space:]]*$/{f=1;exit} END{exit !f}' "$1"; }
_exp_uses() { awk '/^---[[:space:]]*$/{fm++;next} fm!=1{next} /^experimental:[[:space:]]*$/{s=1;next} s&&/^[^[:space:]]/{s=0;u=0} s&&/^[[:space:]]+uses:/{l=$0;sub(/^[[:space:]]+uses:[[:space:]]*/,"",l);sub(/[[:space:]]*#.*$/,"",l);if(l~/^\[/){gsub(/[][[:space:]]/,"",l);m=split(l,a,",");for(i=1;i<=m;i++)if(a[i]!="")n++;u=0}else u=1;next} s&&u&&/^[[:space:]]+-[[:space:]]*[^[:space:]]/{n++;next} s&&u&&/^[[:space:]]+[A-Za-z_]+:/{u=0} END{print n+0}' "$1"; }
_exp_strip() {
	local tmp="$1.exp-strip.$$"
	awk '/^---[[:space:]]*$/{fm++; s=0; print; next} fm==1&&/^experimental:[[:space:]]*$/{s=1;next} fm==1&&s&&/^[[:space:]]+[^[:space:]]/{next} {s=0; print}' "$1" > "$tmp" && cat "$tmp" > "$1"
	rm -f "$tmp"
}

# Promote a private addon from the vault into the bundled public layer.
#
# Doing it by hand fails on a detail that is easy to miss: a note id is derived
# from its PATH, so moving an addon invalidates every id in it and the
# frontmatter check refuses the result.
#
# Promotion is about publication, not reachability: a private addon's SKILL.md
# is linked to agents from the vault too. What promotion adds is that the addon
# ships in the framework, can be packaged and published to the registry, and is
# reviewed as public content.
#
# The enabled marker is state, not payload, and stays in the vault.
#
# An experimental add-on (an `experimental:` block in its SKILL.md or
# manifest.md) needs two recorded uses before it is promoted; --allow-experimental
# is the owner's explicit override. The block is removed on promotion: the
# add-on graduates. Block shape: "Experimental skills and add-ons" in
# system/skills.md.
cmd_promote() {
	local id="${1:?usage: promote <id> [--dry-run] [--allow-experimental]}" dry=0 allow_exp=0 a
	shift
	for a in "$@"; do
		case "$a" in
			--dry-run) dry=1 ;;
			--allow-experimental) allow_exp=1 ;;
			*) echo "promote: unknown option: $a" >&2; return 1 ;;
		esac
	done
	local src="$STATE/$id" dst="$ROOT_DIR/system/addons/$id"

	[ -f "$src/manifest.md" ] || { echo "No private addon at $src (needs manifest.md)" >&2; return 1; }
	[ -e "$dst" ] && { echo "system/addons/$id already exists; nothing to promote" >&2; return 1; }

	local ef uses
	for ef in "$src/SKILL.md" "$src/manifest.md"; do
		[ -f "$ef" ] && _exp_has "$ef" || continue
		uses="$(_exp_uses "$ef")"
		if [ "$uses" -lt 2 ] && [ "$allow_exp" -ne 1 ]; then
			echo "Addon $id is experimental with $uses recorded use(s) ($(basename "$ef")); promotion needs 2." >&2
			echo "  Record each real application under experimental.uses, or keep it in the vault until it earns its second use." >&2
			echo "  The owner can override explicitly: addons.sh promote $id --allow-experimental" >&2
			return 1
		fi
	done

	# Promotion IS publication: these files leave the private layer and ship in
	# every release. Refuse rather than warn.
	if ! (cd "$ROOT_DIR" && bash scripts/privacy-scan.sh --dir "$src" >/dev/null 2>&1); then
		echo "Privacy scan flagged $id; not promoting. Run: bash scripts/privacy-scan.sh" >&2
		return 1
	fi

	local moved=0 f
	for f in "$src"/*; do
		[ -e "$f" ] || continue
		[ "$(basename "$f")" = "enabled" ] && continue
		moved=$((moved + 1))
		[ "$dry" -eq 1 ] && { echo "  would move $(basename "$f")"; continue; }
		mkdir -p "$dst"
		mv "$f" "$dst/"
	done
	[ "$moved" -gt 0 ] || { echo "Nothing to move besides the enabled marker" >&2; return 1; }
	if [ "$dry" -eq 1 ]; then echo "promote: dry run, nothing written."; return 0; fi

	# Ids are path-derived, so every one of them is now wrong. Regenerate rather
	# than asking anyone to retype a UUID by hand.
	local rewritten=0 md rel newid
	while IFS= read -r md; do
		grep -qE '^id:' "$md" || continue
		rel="${md#"$ROOT_DIR"/}"; rel="${rel%.md}"
		newid="$(bash "$ROOT_DIR/scripts/uuid5-gen.sh" "$rel")" || continue
		[ -n "$newid" ] || continue
		perl -0pi -e "s/^id:.*\$/id: $newid/m" "$md"
		rewritten=$((rewritten + 1))
	done < <(find "$dst" -name '*.md' -type f)

	# The add-on graduates: no experimental block ships in the framework.
	for ef in "$dst/SKILL.md" "$dst/manifest.md"; do
		[ -f "$ef" ] && _exp_has "$ef" || continue
		_exp_strip "$ef"
		echo "  removed the experimental block from $(basename "$ef") (graduated)"
	done

	echo "Promoted $id: $moved file(s) to system/addons/$id, $rewritten id(s) regenerated."
	echo "  enabled marker left in $src (state, not payload)"
	echo "  next: run bash scripts/setup/setup-skills.sh, then bash scripts/configure-pi.sh"
}

# Scaffold a brand-new addon into vault/addons/<id>/ from the _template.
# Own/experimental addons live in the local layer: outside git and releases,
# promotable to system/addons later via the promote flow.
cmd_new() {
	local id="${1:?usage: new <id> [name]}"; shift || true
	local name="${*:-$id}"
	if ! printf '%s' "$id" | grep -qE '^[a-z0-9-]+$'; then
		echo "Addon id must be lowercase kebab-case: $id" >&2
		return 1
	fi
	local target="$STATE/$id"
	if [ -f "$target/manifest.md" ] || [ -f "$REGISTRY/$id/manifest.md" ]; then
		echo "Addon already exists: $id" >&2
		return 1
	fi
	mkdir -p "$target"
	cp -R "$REGISTRY/_template/." "$target/"
	local f
	for f in "$target/manifest.md" "$target/README.md"; do
		[ -f "$f" ] || continue
		sed -i.bak "s/your-addon-id/$id/g; s/Your Addon Name/$name/g; s|your-handle|$DEFAULT_MAINTAINER|g" "$f"
	done
	rm -f "$target"/*.bak
	# A new own add-on starts as an experiment: it is promoted to system/addons
	# only after two real uses (system/skills.md, "Experimental skills and
	# add-ons"). The block goes in the SKILL.md when the template ships one,
	# else in the manifest, closing its frontmatter.
	local ef="$target/manifest.md"
	[ -f "$target/SKILL.md" ] && ef="$target/SKILL.md"
	if ! _exp_has "$ef"; then
		local tmp="$ef.exp-new.$$"
		awk -v d="$(date +%Y-%m-%d)" '
			/^---[[:space:]]*$/ { fm++; if (fm == 2) { print "experimental:"; print "  since: " d; print "  uses: []"; print "  promote_when: second real use without changing the procedure" } }
			{ print }' "$ef" > "$tmp" && cat "$tmp" > "$ef"
		rm -f "$tmp"
	fi
	echo "Scaffolded $target — edit manifest.md and README.md, then: addons.sh install $id"
	echo "  experimental since today: record each real use under experimental.uses; promote after two"
}

# ---- registries (Docker-style: default built-in, own registries addable) ----
need_jq() {
	command -v jq >/dev/null 2>&1 && return 0
	echo "jq is required for registry commands (install: brew install jq)" >&2
	return 1
}

# Seed the registries file with an empty named-registry list on first mutation.
# The default registry is NOT stored here — it is always resolved dynamically
# (see registries_list), so re-pointing it always takes effect and never goes
# stale once you add other registries.
_registries_init() {
	[ -f "$REGISTRIES_FILE" ] && return 0
	mkdir -p "$(dirname "$REGISTRIES_FILE")"
	jq -n '{registries: []}' > "$REGISTRIES_FILE"
}

# Print "name<TAB>url<TAB>token_from" per registry: the dynamic default FIRST,
# then the named registries from the file (excluding any legacy "default"
# entry). token_from is empty for a public registry. Default is always present
# (it has env/file/default fallbacks), so this never yields zero.
registries_list() {
	printf '%s\t%s\t%s\n' "$DEFAULT_REGISTRY_NAME" "$DEFAULT_REGISTRY_URL" "$DEFAULT_TOKEN_FROM"
	if [ -s "$REGISTRIES_FILE" ] && jq -e '.registries | type == "array"' "$REGISTRIES_FILE" >/dev/null 2>&1; then
		jq -r --arg off "$DEFAULT_REGISTRY_NAME" \
			'.registries[] | select(.name != $off) | "\(.name)\t\(.url)\t\(.token_from // "")"' "$REGISTRIES_FILE"
	elif [ -f "$REGISTRIES_FILE" ]; then
		echo "WARN: $REGISTRIES_FILE is empty/invalid — ignoring (using default only)" >&2
	fi
}

# ---- registry auth ----
# A private registry needs a token. A token leaks through a remote URL or a
# process argument list, so the rules here are:
#   - the config stores a reference (keychain:<service> or env:<VAR>), never a token;
#   - a URL with credentials in it is refused;
#   - the token reaches curl through a mode-600 config file (curl -K), never argv;
#   - it is sent only to the registry's own origin, so a zip hosted elsewhere
#     (a public mirror, a CDN) never sees it.
valid_token_ref() {
	printf '%s' "$1" | grep -qE '^(keychain|env):[A-Za-z0-9_.-]+$'
}

# Refuse user:pass@host and token-like query parameters.
url_has_credentials() {
	printf '%s' "$1" | grep -qE '^[A-Za-z][A-Za-z0-9+.-]*://[^/?#]*@' && return 0
	printf '%s' "$1" | grep -qiE '[?&](token|access_token|private_token|api_key|apikey)='
}

# scheme://host[:port] in lower case; empty for file:// and anything unparsable.
url_origin() {
	printf '%s' "$1" | sed -nE 's#^([Hh][Tt][Tt][Pp][Ss]?://[^/?#@]+).*#\1#p' | tr '[:upper:]' '[:lower:]'
}

resolve_token() {
	local ref="$1"
	case "$ref" in
		keychain:*)
			command -v security >/dev/null 2>&1 || { echo "token $ref: no macOS keychain here (use env:<VAR>)" >&2; return 1; }
			security find-generic-password -s "${ref#keychain:}" -w 2>/dev/null \
				|| { echo "token $ref: not found in the keychain" >&2; return 1; } ;;
		env:*)
			local v="${ref#env:}"
			[ -n "${!v:-}" ] || { echo "token $ref: variable is empty or unset" >&2; return 1; }
			printf '%s' "${!v}" ;;
		*) echo "token reference not understood: $ref" >&2; return 1 ;;
	esac
}

# token_transport_ok <origin> — may a token travel to this origin? https always;
# plain http only to loopback or a Tailscale address (100.64.0.0/10, *.ts.net),
# where WireGuard already encrypts the hop. A LAN or internet host over http
# would carry the token, and the index it signs, in clear text.
token_transport_ok() {
	local origin="$1" host ip a b
	case "$origin" in https://*) return 0 ;; http://*) ;; *) return 1 ;; esac
	host="${origin#http://}"; host="${host%:*}"; host="${host#[}"; host="${host%]}"
	case "$host" in localhost | ::1 | *.ts.net) return 0 ;; esac
	if printf '%s' "$host" | grep -qE '^[0-9]+(\.[0-9]+){3}$'; then
		ip="$host"
	elif command -v getent >/dev/null 2>&1; then
		ip="$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1{print $1}')"
	elif command -v dscacheutil >/dev/null 2>&1; then
		ip="$(dscacheutil -q host -a name "$host" 2>/dev/null | awk '/^ip_address:/{print $2; exit}')"
	fi
	IFS=. read -r a b _ <<<"${ip:-}"
	[ "${a:-}" = 127 ] && return 0
	[ "${a:-}" = 100 ] && [ "${b:-0}" -ge 64 ] && [ "${b:-0}" -le 127 ] && return 0
	return 1
}

# registry_curl <registry-name> <target-url> <curl args...>
# Runs curl, adding the registry's token only when the target has the same
# origin as the registry's own URL, over a transport token_transport_ok accepts.
registry_curl() {
	local reg="$1" target="$2"; shift 2
	local rname rurl ref="" line
	while IFS="$TAB" read -r rname rurl line; do
		if [ "$rname" = "$reg" ]; then ref="$line"; break; fi
	done < <(registries_list)
	if [ -z "$ref" ] || [ -z "$(url_origin "$target")" ] || [ "$(url_origin "$target")" != "$(url_origin "$rurl")" ]; then
		curl "$@"; return
	fi
	if ! token_transport_ok "$(url_origin "$rurl")"; then
		echo "registry $reg: refusing to send its token over plain http to $(url_origin "$rurl"); use https or a Tailscale address" >&2
		return 1
	fi
	local token cfg rc
	token="$(resolve_token "$ref")" || return 1
	cfg="$(mktemp)" || return 1
	chmod 600 "$cfg"
	printf 'header = "Authorization: token %s"\n' "$token" > "$cfg"
	curl -K "$cfg" "$@"; rc=$?
	rm -f "$cfg"
	return "$rc"
}

# Parse "--token-from <ref>" out of the remaining args into REG_TOKEN_FROM.
_parse_token_from() {
	REG_TOKEN_FROM=""
	while [ $# -gt 0 ]; do
		case "$1" in
			--token-from) REG_TOKEN_FROM="${2:-}"; shift 2 || true
				valid_token_ref "$REG_TOKEN_FROM" || { echo "--token-from needs keychain:<service> or env:<VAR>" >&2; return 1; } ;;
			--token-from=*) REG_TOKEN_FROM="${1#--token-from=}"; shift
				valid_token_ref "$REG_TOKEN_FROM" || { echo "--token-from needs keychain:<service> or env:<VAR>" >&2; return 1; } ;;
			*) echo "unknown option: $1" >&2; return 1 ;;
		esac
	done
}

_refuse_credential_url() {
	if url_has_credentials "$1"; then
		echo "Refusing a registry URL with credentials in it. Store the token in the keychain" >&2
		echo "  and pass --token-from keychain:<service> (or env:<VAR>) instead." >&2
		return 1
	fi
}

cmd_registry() {
	need_jq || return 1
	local sub="${1:-list}"; shift || true
	local tmp
	case "$sub" in
		list)
			printf '%-16s %-26s %s\n' "NAME" "TOKEN" "URL"
			registries_list | awk -F'\t' '{ printf "%-16s %-26s %s\n", $1, ($3 == "" ? "-" : $3), $2 }'
			;;
		add)
			local name="${1:?usage: registry add <name> <url> [--token-from <ref>]}"
			local url="${2:?usage: registry add <name> <url> [--token-from <ref>]}"
			shift 2
			_parse_token_from "$@" || return 1
			_refuse_credential_url "$url" || return 1
			if [ "$name" = "$DEFAULT_REGISTRY_NAME" ]; then
				echo "'$DEFAULT_REGISTRY_NAME' is managed separately — use 'registry default <url>'." >&2
				return 1
			fi
			if ! printf '%s' "$name" | grep -qE '^[a-z0-9-]+$'; then
				echo "Invalid registry name (lowercase kebab-case): $name" >&2
				return 1
			fi
			_registries_init
			if registries_list | cut -f1 | grep -qx "$name"; then
				echo "Registry '$name' already exists (remove it first)" >&2
				return 1
			fi
			tmp="$(mktemp)"
			jq --arg n "$name" --arg u "$url" --arg t "$REG_TOKEN_FROM" \
				'.registries += [{name: $n, url: $u} + (if $t == "" then {} else {token_from: $t} end)]' \
				"$REGISTRIES_FILE" > "$tmp" && mv "$tmp" "$REGISTRIES_FILE"
			echo "Added registry $name -> $url${REG_TOKEN_FROM:+ (token from $REG_TOKEN_FROM)}"
			;;
		remove)
			local name="${1:?usage: registry remove <name>}"
			if [ "$name" = "$DEFAULT_REGISTRY_NAME" ]; then
				echo "Cannot remove '$DEFAULT_REGISTRY_NAME' — use 'registry default reset' to restore the default." >&2
				return 1
			fi
			_registries_init
			tmp="$(mktemp)"
			jq --arg n "$name" '.registries |= map(select(.name != $n))' \
				"$REGISTRIES_FILE" > "$tmp" && mv "$tmp" "$REGISTRIES_FILE"
			echo "Removed registry $name"
			;;
		default)
			# Show or set the per-machine "default" registry URL. Persisted to
			# vault/addons/default-url (never shipped). With no arg, prints the
			# active URL and where it comes from. 'reset' restores the default.
			if [ $# -eq 0 ]; then
				local origin="baked default (GitHub)"
				[ -s "$DEFAULT_URL_FILE" ] && origin="$DEFAULT_URL_FILE"
				[ -n "${ADDONS_DEFAULT_URL:-}" ] && origin="ADDONS_DEFAULT_URL env"
				echo "default: $DEFAULT_REGISTRY_URL"
				echo "  source: $origin"
				[ -n "$DEFAULT_TOKEN_FROM" ] && echo "  token from: $DEFAULT_TOKEN_FROM"
				return 0
			fi
			if [ "$1" = "reset" ]; then
				rm -f "$DEFAULT_URL_FILE" "$DEFAULT_TOKEN_FROM_FILE"
				echo "Reset default registry to the baked default: $BAKED_DEFAULT_URL"
				return 0
			fi
			local durl="$1"; shift
			_parse_token_from "$@" || return 1
			_refuse_credential_url "$durl" || return 1
			mkdir -p "$(dirname "$DEFAULT_URL_FILE")"
			printf '%s\n' "$durl" > "$DEFAULT_URL_FILE"
			# a new default URL never inherits the old one's token reference
			if [ -n "$REG_TOKEN_FROM" ]; then
				printf '%s\n' "$REG_TOKEN_FROM" > "$DEFAULT_TOKEN_FROM_FILE"
			else
				rm -f "$DEFAULT_TOKEN_FROM_FILE"
			fi
			echo "Set default registry (this machine) -> $durl${REG_TOKEN_FROM:+ (token from $REG_TOKEN_FROM)}"
			echo "  stored in $DEFAULT_URL_FILE (per-machine; the shipped default stays GitHub)"
			;;
		*) echo "usage: registry list | add <name> <url> [--token-from <ref>] | remove <name> | default [<url> [--token-from <ref>]|reset]" >&2; return 2 ;;
	esac
}

# Fetch a registry index over https:// or file:// (curl handles both).
fetch_index() { # fetch_index <url> [registry-name]
	# raw.githubusercontent.com caches for 300 s; without this header an install
	# in the five minutes after a publish still sees the previous index.
	registry_curl "${2:-}" "$1" -fsSL --max-time "${ADDONS_FETCH_TIMEOUT:-10}" -H "Cache-Control: no-cache" "$1"
}

# Emit candidates across all configured registries, one line per match:
# "registry<TAB>id<TAB>version<TAB>name<TAB>url<TAB>sha256<TAB>author"
# $1: addon id filter ("" = all). Unreachable registries warn and are skipped.
registry_candidates() {
	local want="${1:-}"
	local name url idx _ref err
	while IFS="$TAB" read -r name url _ref; do
		[ -n "$name" ] || continue
		# curl's own noise stays out; a refused token transport is the reason, so it shows.
		err="$(mktemp)"
		if ! idx="$(fetch_index "$url" "$name" 2>"$err")"; then
			grep 'refusing to send its token' "$err" >&2 || true
			rm -f "$err"
			echo "WARN: registry '$name' unreachable: $url" >&2
			continue
		fi
		rm -f "$err"
		printf '%s' "$idx" | jq -r --arg reg "$name" --arg want "$want" '
			.addons[] | select($want == "" or .id == $want) |
			[$reg, .id, .version, .name, .url, .sha256, (.author // ""), (.privacy // ""), (.runtime_requires // "")] | @tsv' 2>/dev/null \
			|| echo "WARN: registry '$name' has a malformed index" >&2
	done < <(registries_list)
}

# What setup's optional add-ons step offers, one per line:
# id<TAB>name<TAB>privacy<TAB>runtime_requires, "-" for an empty field (bash
# `read` with a tab IFS collapses empty fields, which would shift columns).
# Two sources: add-ons already on this machine that are neither enabled nor
# default_enabled (shipped but off, like an opt-in bundled add-on), and registry
# add-ons not on this machine yet, newest version per id. A local add-on whose
# `os:` names another platform is left out; registry entries carry no os: yet,
# so they are not filtered by platform. Installing one goes through `install`,
# which asks the privacy question and offers the declared runtimes.
cmd_offerable() {
	need_jq || return 1
	local id m os here
	case "$(uname -s)" in Darwin) here=macos ;; Linux) here=linux ;; *) here=other ;; esac
	for id in $(all_addon_ids); do
		[ "$id" = "_template" ] && continue
		is_enabled "$id" && continue
		m="$(manifest_path "$id")"
		grep -qE '^default_enabled:[[:space:]]*(true|yes)[[:space:]]*$' "$m" 2>/dev/null && continue
		os="$(_field "$m" os)"
		case "${os:-any}" in any|"$here") ;; *) continue ;; esac
		printf '%s\t%s\t%s\t%s\n' "$id" "$(_field "$m" name)" "$(_field "$m" privacy)" "$(_field "$m" runtime_requires)"
	done | awk -F'\t' -v OFS='\t' '{ for (i = 1; i <= 4; i++) if ($i == "") $i = "-"; print }'
	local have; have=" $(all_addon_ids | tr '\n' ' ') "
	registry_candidates "" | sort -t"$TAB" -k2,2 -k3,3rV | awk -F'\t' -v OFS='\t' -v have="$have" '
		!seen[$2]++ && index(have, " " $2 " ") == 0 {
			n = ($4 == "" ? "-" : $4); p = ($8 == "" ? "-" : $8); r = ($9 == "" ? "-" : $9)
			print $2, n, p, r }'
}

# Merged view: local + bundled addons first, then registry hits.
# Dupes across registries sort newest-first; the newest of a dupe group is marked.
cmd_search() {
	need_jq || return 1
	local term="${1:-}"
	local id m ver name auth
	printf '%-22s %-9s %-12s %-16s %s\n' "ID" "VERSION" "SOURCE" "AUTHOR" "NAME"
	for id in $(all_addon_ids); do
		if [ -n "$term" ] && ! printf '%s' "$id" | grep -qi "$term"; then continue; fi
		m="$(manifest_path "$id")"
		ver="$(_field "$m" version)"
		name="$(_field "$m" name)"
		auth="$(_field "$m" author)"; [ -n "$auth" ] || auth="$DEFAULT_MAINTAINER"
		printf '%-22s %-9s %-12s %-16s %s\n' "$id" "${ver:--}" "$(addon_source "$id")" "$auth" "$name"
	done
	registry_candidates "" | {
		if [ -n "$term" ]; then grep -i "$term" || true; else cat; fi
	} | sort -t"$TAB" -k2,2 -k3,3rV | awk -F'\t' '
		{ rows[NR] = $0; ids[NR] = $2; cnt[$2]++ }
		END {
			for (i = 1; i <= NR; i++) {
				split(rows[i], f, "\t")
				mark = (cnt[ids[i]] > 1 && !(seen[ids[i]]++)) ? "  ← newest" : ""
				auth = (f[7] == "" ? "unknown" : f[7])
				printf "%-22s %-9s %-12s %-16s %s%s\n", f[2], f[3], f[1], auth, f[4], mark
			}
		}'
}

main() {
	local cmd="${1:-status}"; shift || true
	case "$cmd" in
		_field)    _field "$@" ;;
		_support)  _support "$@" ;;
		_sha256)   sha256_hex "$@" ;;
		_list)     _list "$@" ;;
		_privacy)  cmd_privacy "$@" ;;
		status)    cmd_status "$@" ;;
		update)    cmd_update "$@" ;;
		enable)    cmd_enable "$@" ;;
		disable)   cmd_disable "$@" ;;
		install)   cmd_install "$@" ;;
		uninstall) cmd_uninstall "$@" ;;
		new)       cmd_new "$@" ;;
		promote)   cmd_promote "$@" ;;
		registry)  cmd_registry "$@" ;;
		search)    cmd_search "$@" ;;
		offerable) cmd_offerable "$@" ;;
		configure) cmd_configure "$@" ;;
		onboard)   cmd_onboard "$@" ;;
		check)     cmd_check "$@" ;;
		test)      cmd_test "$@" ;;
		clients)   cmd_clients "$@" ;;
		*) echo "Unknown command: $cmd" >&2; exit 2 ;;
	esac
}
main "$@"

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-cmdb-coverage.sh — ADVISORY CMDB coverage audit. Never fails (exit 0), never
# wired into doctor.sh: infrastructure is per-machine, so this must not break another
# machine's shared doctor. Reports CIs with no relationships, git remote hosts of
# the two default checkouts that have no matching device note, and devices that exist
# (on the tailnet, or as an ~/.ssh/config host) but have no CI in any space.
#
# Env (tests): CMDB_TAILSCALE_JSON  file with `tailscale status --json`, or "none" to skip
#              CMDB_SSH_CONFIG      ssh config to read (default ~/.ssh/config)
set -euo pipefail
# shellcheck source=scripts/lib/vault.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/vault.sh"
LOCAL_DIR="$VAULT_DIR"
SPACE=""
if [ "${1:-}" = "--space" ]; then
	[ -n "${2:-}" ] || { echo "check-cmdb-coverage: --space requires a slug argument" >&2; exit 2; }
	SPACE="$2"; shift 2
fi
SPACE="${SPACE:-${AGENTBRAIN_CONTEXT:-${AGENTBRAIN_SPACE:-}}}"
if [ -n "$SPACE" ]; then CI_BASE="$LOCAL_DIR/spaces/$SPACE"; else CI_BASE="$LOCAL_DIR"; fi
CI_DIRS=("$CI_BASE/devices" "$CI_BASE/integrations")
PROJECTS_DIR="$CI_BASE/projects"

_ci_field() {  # <file> -> the ci: value (empty if none)
	awk '/^---[[:space:]]*$/{fm++; next} fm==1 && /^ci:[[:space:]]/{sub(/^ci:[[:space:]]*/,""); gsub(/[[:space:]]/,""); print; exit}' "$1"
}

_has_relation() {  # <file> -> 0 if any of the 3 relation fields present IN FRONTMATTER
	# Frontmatter-scoped to match brain-cmdb's _relfield: a `hosted_on:`-looking line
	# in the note BODY (e.g. an example) must not count as a real relation, or the two
	# CMDB tools would give contradictory answers for the same note.
	awk '
		/^---[[:space:]]*$/ { fm++; next }
		fm==1 && /^(hosted_on|depends_on|provides):/ { found=1; exit }
		END { exit !found }
	' "$1"
}

echo "CMDB coverage (advisory) — ${SPACE:+space:$SPACE }$CI_BASE"

# 1. CIs with no relationships.
found_orphan=0
for d in "${CI_DIRS[@]}"; do
	[ -d "$d" ] || continue
	for f in "$d"/*.md; do
		[ -f "$f" ] || continue
		case "$(basename "$f")" in index.md|README.md) continue ;; esac
		if ! _has_relation "$f"; then
			echo "  · $(basename "$f" .md) (no relations)"; found_orphan=1
		fi
	done
done
if [ "$found_orphan" -eq 0 ]; then
	echo "  all CIs carry at least one relation."
fi

# Opted-in project CIs (carry a ci: field) with no relationships.
if [ -d "$PROJECTS_DIR" ]; then
	for f in "$PROJECTS_DIR"/*/index.md; do
		[ -f "$f" ] || continue
		[ -n "$(_ci_field "$f")" ] || continue
		if ! _has_relation "$f"; then
			echo "  · $(basename "$(dirname "$f")") (no relations)"
		fi
	done
fi

# 2. Heuristic: git remote hosts with no device note (best-effort; skipped if the
#    checkouts aren't present). Personal-context only — it inspects the two default
#    personal checkouts, which is meaningless during a --space audit, so skip it there.
if [ -z "$SPACE" ]; then
	for repo in "${AGENTBRAIN_HOME:-$HOME}/Developer/agentBrain-dev" "${AGENTBRAIN_HOME:-$HOME}/Developer/agentBrain"; do
		[ -d "$repo/.git" ] || continue
		url="$(git -C "$repo" remote get-url origin 2>/dev/null || true)"
		host="$(printf '%s' "$url" | sed -E 's#^[a-z]+://##; s#/.*$##; s#:[0-9]+$##; s#.*@##')"
		[ -n "$host" ] || continue
		if ! ls "$LOCAL_DIR/devices/"*.md >/dev/null 2>&1 || ! grep -rqiF "$host" "$LOCAL_DIR/devices/" 2>/dev/null; then
			echo "  · remote host '$host' ($(basename "$repo")) has no device note"
		fi
	done
fi

# 3. Devices that exist but have no CI: every device gets a CMDB check. The tailnet
#    lists every device that ever joined, online or not; ssh config hosts are how this
#    machine reaches the rest. A device is known when a device or integration note in ANY
#    space is named after it or mentions its name or address: a client's machine lives in
#    that client's space, and a check that looked at one space only would report it as
#    new. Names in vault/config/cmdb-ignore.txt (one per line, # comments) are devices
#    deliberately not tracked.
if [ -z "$SPACE" ]; then
	ci_files="$(find "$LOCAL_DIR/devices/" "$LOCAL_DIR/integrations/" "$LOCAL_DIR/spaces/" \
		\( -path '*/devices/*.md' -o -path '*/integrations/*.md' \) -type f 2>/dev/null || true)"
	ignore_file="$LOCAL_DIR/config/cmdb-ignore.txt"
	# Only a CI's own identifying frontmatter counts: hostname, addresses and aliases. A name
	# in another note's body is a mention, not a CI (a server's note that names the hosts it
	# talks to), and a word in a display name is not an identity (a device "box" is not
	# known because another device's display name reads "Example Box Pro").
	fm_all="$(mktemp)"
	while IFS= read -r f; do
		[ -n "$f" ] || continue
		awk '/^---[[:space:]]*$/{fm++; next}
			fm==1 && /^(hostname|hostnames|tailscale_ip|lan_ip|public_ip|aliases|alias|ssh_alias|ssh_aliases|dns_name|fqdn):/ {print}' "$f"
	done <<< "$ci_files" > "$fm_all"
	_known() {  # <name> [address...] -> 0 when a CI covers it
		local n a f
		n="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"; shift
		[ -n "$n" ] || return 0
		if [ -f "$ignore_file" ] && sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' "$ignore_file" | tr '[:upper:]' '[:lower:]' | grep -qxF "$n"; then return 0; fi
		while IFS= read -r f; do
			[ -n "$f" ] || continue
			[ "$(basename "$f" .md | tr '[:upper:]' '[:lower:]')" = "$n" ] && return 0
		done <<< "$ci_files"
		grep -qiwF -e "$n" "$fm_all" && return 0
		for a in "$@"; do
			[ -n "$a" ] || continue
			grep -qwF -e "$a" "$fm_all" && return 0
		done
		return 1
	}
	new_found=0
	ts_json="${CMDB_TAILSCALE_JSON:-}"
	ts_tmp=""
	if [ -z "$ts_json" ] && command -v tailscale >/dev/null 2>&1; then
		ts_tmp="$(mktemp)"; tailscale status --json > "$ts_tmp" 2>/dev/null || : > "$ts_tmp"; ts_json="$ts_tmp"
	fi
	if [ -n "$ts_json" ] && [ "$ts_json" != none ] && [ -s "$ts_json" ] && command -v python3 >/dev/null 2>&1; then
		# One line per device: name<TAB>os<TAB>online<TAB>ip<TAB>last seen
		while IFS=$'\t' read -r name os online ip seen; do
			_known "$name" "$ip" && continue
			state="online"; [ "$online" = True ] || state="offline since ${seen:0:10}"
			echo "  · new device '$name' (tailnet, $os, $state, $ip) has no CI: bash scripts/new-note.sh device vault/devices/$name"
			new_found=1
		done < <(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
for p in [d.get("Self", {})] + list((d.get("Peer") or {}).values()):
    name = (p.get("DNSName") or "").split(".")[0] or p.get("HostName") or ""
    ip = (p.get("TailscaleIPs") or [""])[0]
    print("\t".join([name.lower(), p.get("OS", ""), str(p.get("Online", False)), ip, p.get("LastSeen", "")]))
' "$ts_json" 2>/dev/null)
	fi
	[ -n "$ts_tmp" ] && rm -f "$ts_tmp"
	ssh_cfg="${CMDB_SSH_CONFIG:-$HOME/.ssh/config}"
	if [ -f "$ssh_cfg" ]; then
		# Host aliases without wildcards, each with its HostName when one follows.
		while IFS=$'\t' read -r alias hostname; do
			_known "$alias" "$hostname" && continue
			[ -n "$hostname" ] && _known "${hostname%%.*}" "$hostname" && continue
			echo "  · ssh host '$alias'${hostname:+ ($hostname)} has no CI: add a device or integration note, or list it in vault/config/cmdb-ignore.txt"
			new_found=1
		done < <(awk '
			tolower($1) == "host" { if (a != "") print a "\t" h; a = ""; h = ""; if (NF == 2 && $2 !~ /[*?!]/) a = $2; next }
			tolower($1) == "hostname" { h = $2 }
			END { if (a != "") print a "\t" h }
		' "$ssh_cfg")
	fi
	rm -f "$fm_all"
	[ "$new_found" -eq 0 ] && echo "  every tailnet device and ssh host has a CI."
fi

echo "check-cmdb-coverage: advisory only, nothing enforced."
exit 0

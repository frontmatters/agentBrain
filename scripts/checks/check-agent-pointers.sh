#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-agent-pointers.sh — do the paths handed to each agent still exist?
#
# Every agent gets a pointer block naming the files to read at session start. The setup
# scripts rewrite a stale block (agentbrain_pointer_sync), but only when they run, and a
# pointer file can also be edited by hand or name a path that was renamed since. A block
# whose paths no longer exist fails silently: no error, no warning, simply no knowledge.
# This check reads the pointer file of every agent setup writes one for (the same
# list as check-installed-pointers) and Pi's agents.md, and fails on a path that is gone.
#
# It checks the framework paths a block names: <brain>/system/... under the checkout
# and under the alias setup writes (<home>/agentBrain), and the relative system/...
# paths in Pi's agents.md. Vault paths are the owner's content and optional by design
# (a fresh vault has no team preferences), so they are not checked.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# shellcheck source=scripts/lib/agent-dirs.sh
. "$ROOT/scripts/lib/agent-dirs.sh"
errors=0; checked=0

# A path as an extended-regex literal.
_re_escape() { printf '%s' "$1" | sed 's/[][\.*^$()+?{}|]/\\&/g'; }
ALIAS="${AGENTBRAIN_HOME:-$HOME}/agentBrain"
prefix_re="$(_re_escape "$ROOT")"
[ "$ALIAS" != "$ROOT" ] && prefix_re="($prefix_re|$(_re_escape "$ALIAS"))"

check_file() {  # $1 = label, $2 = file containing pointers, $3 = "relative" for system/... paths
	local label="$1" file="$2" how="${3:-absolute}"
	[ -f "$file" ] || return 0
	local paths path
	# One grep over the whole file, not a process substitution per line: macOS
	# /bin/bash 3.2 aborts now and then when a loop opens hundreds of them.
	if [ "$how" = relative ]; then
		paths="$(grep -oE '`system/[A-Za-z0-9/._-]+`' "$file" | tr -d '`' | sed "s#^#$ROOT/#" | sort -u || true)"
	else
		paths="$(grep -oE "${prefix_re}/system/[A-Za-z0-9/._-]+" "$file" | sed 's/[.]$//' | sort -u || true)"
	fi
	while read -r path; do
		[ -n "$path" ] || continue
		checked=$((checked + 1))
		if [ ! -e "$path" ]; then
			echo "  ${label}: points to something that does not exist: ${path#"${AGENTBRAIN_HOME:-$HOME}"/}" >&2
			errors=$((errors + 1))
		fi
	done <<< "$paths"
}

BASE="${AGENTBRAIN_HOME:-$HOME}"
check_file "Claude Code" "$(claude_rules_file)"
check_file "Gemini CLI" "$BASE/.gemini/GEMINI.md"
check_file "Copilot CLI" "$(copilot_instructions_file)"
check_file "Hermes" "${HERMES_HOME:-$BASE/.hermes}/SOUL.md"
check_file "Devin Desktop" "$BASE/.config/devin/AGENTS.md"
check_file "Devin Desktop Cascade" "$BASE/.codeium/windsurf/memories/global_rules.md"
check_file "Cline" "$BASE/Documents/Cline/Rules/agentBrain.md"
check_file "OpenCode" "$BASE/.config/opencode/agentbrain-pointer.md"
check_file "Pi" "$ROOT/system/pi-config/agents.md" relative

if [ "$errors" -gt 0 ]; then
	echo "check-agent-pointers: $errors dead pointer(s) out of $checked" >&2
	exit 1
fi
echo "check-agent-pointers: ok ($checked pointer(s), all present)"

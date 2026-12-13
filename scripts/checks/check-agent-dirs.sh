#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-agent-dirs.sh — an agent's config directory is resolved, never spelled.
#
# scripts/lib/agent-dirs.sh is the one place that knows where Claude Code, Pi,
# Copilot, Gemini and Codex keep their config. Before it existed, six add-ons
# each spelled "$HOME/.claude/settings.json" themselves, one honoured
# CLAUDE_CONFIG_DIR, one honoured AGENTBRAIN_HOME, and a user who had moved
# Claude's config got three different answers to the same question.
#
# Flagged: a shell line that reaches .claude, .pi, .copilot, .gemini or .codex
# through $HOME, ~, AGENT_HOME, AGENTBRAIN_HOME or agent_home. A Python or
# TypeScript file that names one of those directories without reading
# AGENTBRAIN_HOME itself (it cannot source the shell resolver, so it must be one).
# Comments are not flagged: naming the defect is not the defect. Tests build fake
# homes on purpose and are out of scope, as are the resolver and this check.
#
#   scripts/checks/check-agent-dirs.sh
set -uo pipefail
ROOT="$(cd -P "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd -P)"
cd "$ROOT" || exit 1

DIRS='claude|pi|copilot|gemini|codex'
# Shell: any home spelling, then /.<agent>. ~ counts only when it starts a path.
RE_SH="(\\\$\\{?HOME\\}?|\\\$\\{?AGENT_HOME\\}?|\\\$\\{AGENTBRAIN_HOME:-\\\$HOME\\}|\\\$\\{?AGENTBRAIN_HOME\\}?|\\\$\\(agent_home\\)|HOME_DIR\\}?|[\"' ]~|^~)/\\.($DIRS)([/\"'\\\$[:space:]]|$)"
# Python/TypeScript cannot source the shell resolver. A file that names an agent
# directory must therefore be a resolver in its own language: it reads
# AGENTBRAIN_HOME itself (and the agent's own override). A file that names the
# directory without reading AGENTBRAIN_HOME is the spelled path.
RE_PY="[\"']\\.($DIRS)[/\"']"

SCOPE="scripts system"
REG="$ROOT/scripts/lib/exemptions.tsv"
exempt() { # exempt <path>
	[ -f "$REG" ] || return 1
	local check pattern _expires _reason
	while IFS=$'\t' read -r check pattern _expires _reason; do
		[ "${check:-}" = "agent-dirs" ] || continue
		[ -n "${pattern:-}" ] || continue
		# The register holds globs, so the expansion is meant to glob here.
		# shellcheck disable=SC2254
		case "$1" in $pattern) return 0 ;; esac
	done < "$REG"
	return 1
}

fail=0; checked=0; exempted=0
while IFS= read -r f; do
	[ -n "$f" ] || continue
	case "$f" in
		*/lib/agent-dirs.sh|*/check-agent-dirs.sh) continue ;;   # the resolver and the rule
		*/tests/*|*/negative/*|*/fixtures/*) continue ;;          # fake homes on purpose
		*/node_modules/*|*/dist/*) continue ;;
	esac
	checked=$((checked + 1))
	exempt "$f" && { exempted=$((exempted + 1)); continue; }
	case "$f" in
		*.sh) re="$RE_SH" ;;
		*)    re="$RE_PY"; grep -q 'AGENTBRAIN_HOME' "$f" && continue ;;
	esac
	while IFS= read -r n; do
		[ -n "$n" ] || continue
		printf '  ✗ %s:%s:%s\n' "$f" "$n" "$(sed -n "${n}p" "$f" | sed 's/^[[:space:]]*//')"
		fail=1
	done < <(grep -nE "$re" "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*(#|//|\*)' | cut -d: -f1)
done < <(find $SCOPE -type f \( -name '*.sh' -o -name '*.py' -o -name '*.ts' -o -name '*.mjs' \) 2>/dev/null | sort)

if [ "$checked" -eq 0 ]; then
	printf 'check-agent-dirs: no files in scope — has the layout moved?\n' >&2
	exit 1
fi
if [ "$fail" -ne 0 ]; then
	printf 'check-agent-dirs: an agent config directory is spelled instead of resolved.\n' >&2
	printf '  Source scripts/lib/agent-dirs.sh and call claude_config_dir, pi_agent_dir, copilot_dir, gemini_dir or codex_dir.\n' >&2
	exit 1
fi
printf 'check-agent-dirs: ok (%d file(s), %d exempted; agent config dirs come from scripts/lib/agent-dirs.sh)\n' "$checked" "$exempted"

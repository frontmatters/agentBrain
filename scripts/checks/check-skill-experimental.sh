#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-skill-experimental.sh — experiments either earn their second use or get
# a decision.
#
# `deprecated:` formalises the END of a skill's lifecycle; `experimental:`
# formalises the START. The rule it carries: apply or promote something only
# once it proved useful twice. The block (same shape for a skill's SKILL.md and
# an add-on's SKILL.md or manifest.md):
#
#   experimental:
#     since: 2026-10-18          # required, YYYY-MM-DD
#     uses:                      # real applications so far (may be empty)
#       - first-study-2026-10-18
#     promote_when: second use on a different subject   # optional
#
# Warnings only, never a failure: an experiment that waits is a decision the
# owner still has to make, not broken work.
#
#   WARN  `since` missing or not a YYYY-MM-DD date.
#   WARN  `since` older than EXPERIMENTAL_STALE_DAYS (default 60) with fewer
#         than 2 uses: decide to promote, keep (record the use), or remove.
#   WARN  the same skill is both deprecated and experimental.
#
# Scanned: system/skills, vault/skills, system/addons and vault/addons (an
# add-on's SKILL.md first, else its manifest.md). Docs: "Experimental skills
# and add-ons" in system/skills.md.
#
# Env: EXPERIMENTAL_STALE_DAYS  days before a lacking experiment is flagged (60)
#      EXPERIMENTAL_CHECK_ROOT  root to scan instead of the checkout (tests)
# Exit codes: always 0.
# Bash 3.2 compatible.
set -uo pipefail
shopt -s nullglob

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
cd "${EXPERIMENTAL_CHECK_ROOT:-$ROOT_DIR}" || exit 0

STALE_DAYS="${EXPERIMENTAL_STALE_DAYS:-60}"
case "$STALE_DAYS" in ''|*[!0-9]*) echo "check-skill-experimental: EXPERIMENTAL_STALE_DAYS '$STALE_DAYS' is not a number; using 60"; STALE_DAYS=60 ;; esac
# The cutoff as an ISO date; ISO dates compare correctly as strings.
CUTOFF="$(date -v-"${STALE_DAYS}"d +%Y-%m-%d 2>/dev/null || date -d "-${STALE_DAYS} days" +%Y-%m-%d)"

# A top-level `<key>:` block in the FIRST frontmatter only: a YAML example in
# the body (a code fence in the docs) is not a block.
has_block() { awk -v k="$2" '/^---[[:space:]]*$/{fm++; if(fm>1)exit; next} fm==1&&$0~"^"k":[[:space:]]*$"{f=1;exit} END{exit !f}' "$1"; }
exp_sub() { awk -v k="$2" '/^---[[:space:]]*$/{fm++;next} fm==1&&/^experimental:[[:space:]]*$/{s=1;next} fm==1&&s&&/^[^[:space:]]/{s=0} fm==1&&s&&$0 ~ "^[[:space:]]+"k":"{sub("^[[:space:]]+"k":[[:space:]]*","");sub(/[[:space:]]*#.*$/,"");gsub(/"/,"");gsub(/\047/,"");print;exit}' "$1"; }
# Same counter as skills/bin/skills: a block list or a flow list.
exp_uses() { awk '/^---[[:space:]]*$/{fm++;next} fm!=1{next} /^experimental:[[:space:]]*$/{s=1;next} s&&/^[^[:space:]]/{s=0;u=0} s&&/^[[:space:]]+uses:/{l=$0;sub(/^[[:space:]]+uses:[[:space:]]*/,"",l);sub(/[[:space:]]*#.*$/,"",l);if(l~/^\[/){gsub(/[][[:space:]]/,"",l);m=split(l,a,",");for(i=1;i<=m;i++)if(a[i]!="")n++;u=0}else u=1;next} s&&u&&/^[[:space:]]+-[[:space:]]*[^[:space:]]/{n++;next} s&&u&&/^[[:space:]]+[A-Za-z_]+:/{u=0} END{print n+0}' "$1"; }

active=0 warns=0

# check <label> <file-with-experimental-block> <deprecated? 0|1>
check() {
	local label="$1" f="$2" dep="$3" since uses
	active=$((active + 1))
	since="$(exp_sub "$f" since)"
	uses="$(exp_uses "$f")"
	if [ "$dep" = 1 ]; then
		echo "WARN $label: both deprecated and experimental; an artifact is leaving or arriving, not both. Drop one block ($f)"
		warns=$((warns + 1))
	fi
	if [ -z "$since" ]; then
		echo "WARN $label: experimental block has no 'since' (YYYY-MM-DD) ($f)"
		warns=$((warns + 1)); return
	fi
	if ! printf '%s' "$since" | grep -qE '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'; then
		echo "WARN $label: experimental.since '$since' is not a YYYY-MM-DD date ($f)"
		warns=$((warns + 1)); return
	fi
	if [ "$uses" -lt 2 ] && [[ "$since" < "$CUTOFF" ]]; then
		echo "WARN $label: experimental since $since (over $STALE_DAYS days) with $uses use(s); decide: promote (needs 2 uses), keep (record each real use under experimental.uses), or remove ($f)"
		warns=$((warns + 1)); return
	fi
	printf '  · %s: experimental since %s, %s use(s)\n' "$label" "$since" "$uses"
}

# Skills: the block lives in the SKILL.md.
for f in system/skills/*/SKILL.md vault/skills/*/SKILL.md; do
	[ -f "$f" ] || continue
	has_block "$f" experimental || continue
	d=0; has_block "$f" deprecated && d=1
	check "/$(basename "$(dirname "$f")")" "$f" "$d"
done

# Add-ons: SKILL.md first, else manifest.md (addons.sh new scaffolds it there
# when there is no SKILL.md); deprecated may sit in either.
for dir in system/addons/*/ vault/addons/*/; do
	id="$(basename "$dir")"
	[ "$id" = "_template" ] && continue
	ef=""
	for f in "${dir}SKILL.md" "${dir}manifest.md"; do
		[ -f "$f" ] && has_block "$f" experimental && { ef="$f"; break; }
	done
	[ -n "$ef" ] || continue
	d=0
	for f in "${dir}SKILL.md" "${dir}manifest.md"; do
		[ -f "$f" ] && has_block "$f" deprecated && d=1
	done
	check "add-on $id" "$ef" "$d"
done

if [ "$active" -eq 0 ]; then
	echo "check-skill-experimental: no experimental skills or add-ons"
else
	echo "check-skill-experimental: $active experimental, $warns warning(s)"
fi
exit 0

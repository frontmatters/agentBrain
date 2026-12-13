#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-skill-links.sh — verify that every brain skill is actually installed
# (symlinked) into each detected agent's native skills dir, and that no
# orphaned/broken brain symlinks linger there.
#
# Closes the drift gap where a skill added to system/skills/ or vault/skills/
# after install never becomes visible to agents because setup-skills.sh was
# not re-run.
#
# Mirrors the agent table + brain-symlink boundary of setup-skills.sh:
# entries in an agent dir that are NOT brain symlinks belong to the user and
# are never flagged (setup-skills.sh leaves them untouched too).
#
# Local-only check (agent dirs are machine state, absent in CI).
# Exit codes: 0 ok, 1 drift found. Repair: ${fixcmd}
#
# Bash 3.2 compatible.

set -uo pipefail

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
# VAULT is the checkout (system/skills, system/addons); tests point it at a temp
# registry. The vault (its skills/ and addons/, and the enabled-state) is NOT
# assumed to sit at $VAULT/vault: a worktree has no vault/ and a vault may live
# outside the checkout. It comes from the resolver, as everywhere else
# (AGENTBRAIN_VAULT, then <checkout>/vault). ADDONS_STATE overrides the state dir.
VAULT="${VAULT:-$ROOT_DIR}"
# shellcheck source=scripts/lib/vault.sh
. "$ROOT_DIR/scripts/lib/vault.sh"

# shellcheck source=scripts/lib/agent-dirs.sh
. "$ROOT_DIR/scripts/lib/agent-dirs.sh"
# shellcheck source=scripts/lib/skills.sh
. "$ROOT_DIR/scripts/lib/skills.sh"
VAULT_DIR="$(vault_dir "$VAULT")"
STATE="${ADDONS_STATE:-$VAULT_DIR/addons}"

addon_enabled() { [ -f "$STATE/$1/enabled" ]; }

PASS=0
FAIL=0
WARN=0
ok() { PASS=$((PASS+1)); }
bad() { FAIL=$((FAIL+1)); echo "  ✗ $1"; }
warn() { WARN=$((WARN+1)); echo "  ! $1"; }

# Known entries agentBrain does not link itself: Claude Code's skills synced from
# claude.ai (synced/), and the skills enabled add-ons install themselves, listed in
# their manifest's `provides:` (registry pointers such as anthropic-skills follow
# upstream). SKILL_LINKS_ALLOW adds names (space-separated).
FOREIGN_ALLOW="synced $(skilllib_provided_skills "$STATE" "$VAULT/system/addons:$VAULT_DIR/addons" | tr '\n' ' ') ${SKILL_LINKS_ALLOW:-}"

# Same boundary as setup-skills.sh: a symlink is "ours" when it resolves
# into the brain's skills trees.
is_brain_skill_link() {
	local link="$1" target
	[ -L "$link" ] || return 1
	target="$(readlink "$link")"
	[[ "$target" == *"/system/skills/"* || "$target" == *"/local/skills/"* || "$target" == *"/vault/skills/"* ]]
}

check_agent() {
	local skills_dir="$1" label="$2" fixcmd="$3"
	echo "check-skill-links: ${label} (${skills_dir})"

	if [ ! -d "$skills_dir" ]; then
		bad "skills dir missing — run: ${fixcmd}"
		return
	fi

	# 1. Every vault skill must be linked (or shadowed by a user's own skill).
	local src_root src name target
	for src_root in "$VAULT/system/skills" "$VAULT_DIR/skills"; do
		[ -d "$src_root" ] || continue
		for src in "$src_root"/*/; do
			[ -f "${src}SKILL.md" ] || continue
			name="$(basename "$src")"
			target="$skills_dir/$name"
			if [ -e "$target" ] || [ -L "$target" ]; then
				ok
			else
				bad "$name not installed for ${label} — run: ${fixcmd}"
			fi
		done
	done

	# 1b. Every ENABLED addon that ships a SKILL.md must be linked as well, from
	# both roots setup-skills.sh links from: a bundled add-on and one installed
	# into the vault. An id present in both is checked once.
	local root seen=" "
	for root in "$VAULT/system/addons" "$VAULT_DIR/addons"; do
		[ -d "$root" ] || continue
		for src in "$root"/*/; do
			[ -f "${src}SKILL.md" ] || continue
			name="$(basename "$src")"
			case "$seen" in *" $name "*) continue ;; esac
			seen="$seen$name "
			addon_enabled "$name" || continue
			target="$skills_dir/$name/SKILL.md"
			if [ -e "$target" ] || [ -L "$target" ]; then
				ok
			else
				bad "addon skill $name not installed for ${label} — run: ${fixcmd}"
			fi
		done
	done

	# 2. No orphaned or broken brain symlinks left behind.
	local link
	for link in "$skills_dir"/*; do
		is_brain_skill_link "$link" || continue
		name="$(basename "$link")"
		if [ ! -f "$VAULT/system/skills/$name/SKILL.md" ] && [ ! -f "$VAULT_DIR/skills/$name/SKILL.md" ]; then
			bad "orphaned brain symlink: $name (source gone) — run: ${fixcmd}"
		elif [ ! -e "$link" ]; then
			bad "broken symlink: $name -> $(readlink "$link")"
		else
			ok
		fi
	done

	# 2b. No stale addon-skill links: the addon was disabled or its SKILL.md is gone
	# from both add-on roots. An addon-skill link is <dir>/<id>/SKILL.md pointing
	# into system/addons or vault/addons, whichever root setup-skills.sh used.
	local entry skill found
	for entry in "$skills_dir"/*/; do
		skill="${entry}SKILL.md"
		[ -L "$skill" ] || continue
		name="$(basename "$entry")"
		case "$(readlink "$skill")" in *"/system/addons/"* | *"/vault/addons/"*) : ;; *) continue ;; esac
		found=0
		for root in "$VAULT/system/addons" "$VAULT_DIR/addons"; do
			if [ -f "$root/$name/SKILL.md" ]; then found=1; break; fi
		done
		if [ "$found" -eq 0 ] || ! addon_enabled "$name"; then
			bad "stale addon skill link: $name (disabled or removed) — run: ${fixcmd}"
		elif [ ! -e "$skill" ]; then
			bad "broken addon skill link: $name -> $(readlink "$skill")"
		else
			ok
		fi
	done

	# 3. Skills agentBrain did not install: a folder copied into the agent dir, or a
	# link into another tree. One agent then has a skill the others lack, and it is
	# backed up nowhere. Warned, not failed: it may be deliberate, and it is the
	# owner's to move. Everything checked above is agentBrain's own drift.
	local foreign
	# shellcheck disable=SC2086 # FOREIGN_ALLOW is a word list
	foreign="$(skilllib_foreign_skills "$skills_dir" $FOREIGN_ALLOW)"
	if [ -n "$foreign" ]; then
		while IFS= read -r name; do
			if [ -f "$VAULT/system/skills/$name/SKILL.md" ] || [ -f "$VAULT_DIR/skills/$name/SKILL.md" ]; then
				# Same name as a brain skill: this entry hides agentBrain's own version.
				warn "$name shadows agentBrain's own $name — move it aside, then run: ${fixcmd}"
			else
				warn "$name is outside agentBrain — move it to <vault>/skills/$name/, then run: ${fixcmd}"
			fi
		done <<< "$foreign"
	fi
}

# Detection table ("<detect-dir>|<detect-cmd>|<skills-dir>|<label>"). A config
# directory alone is not proof of an installed agent; it may be stale or created
# by an editor. Require the CLI plus a successful version probe for every client.
#
# The last field is the command that actually repairs this agent, and it is not
# the same for every agent. setup-skills.sh contains no reference to pi at all:
# Pi's skills are linked by configure-pi.sh. Telling a user with an unconfigured
# Pi to run setup-skills.sh sends them to a script that cannot fix it, and the
# check keeps failing after they comply.
AGENTS=(
	"$(claude_config_dir)|claude|$(claude_skills_dir)|Claude Code|bash scripts/setup/setup-skills.sh"
	"$(copilot_dir)|copilot|$(copilot_skills_dir)|Copilot CLI|bash scripts/setup/setup-skills.sh"
	"$(pi_agent_dir)|pi|$(pi_skills_dir)|Pi|bash scripts/configure-pi.sh"
)

detected=0
for _entry in "${AGENTS[@]}"; do
	IFS='|' read -r _det_dir _det_cmd _skills_dir _label _fixcmd <<< "$_entry"
	_detected=false
	if [ -n "$_det_cmd" ] && command -v "$_det_cmd" &>/dev/null && "$_det_cmd" --version </dev/null >/dev/null 2>&1; then
		# Pi is wired by configure-pi.sh, not setup-skills.sh. A host-global pi
		# binary alone must not make a sandbox demand Pi links that were never configured.
		if [ "$_label" != "Pi" ] || [ -d "$_det_dir" ]; then _detected=true; fi
	fi
	if "$_detected"; then
		detected=$((detected + 1))
		check_agent "$_skills_dir" "$_label" "$_fixcmd"
	fi
done

if [ "$detected" -eq 0 ]; then
	echo "check-skill-links: no agents detected — skipping"
	exit 0
fi

if [ "$WARN" -gt 0 ]; then
	echo "check-skill-links: $PASS passed, $FAIL failed, $WARN outside agentBrain"
else
	echo "check-skill-links: $PASS passed, $FAIL failed"
fi
[ "$FAIL" -eq 0 ]

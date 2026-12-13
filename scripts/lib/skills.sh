#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/skills.sh — shared addon-skill linking, sourced by setup-skills.sh (Claude
# Code + Copilot CLI) and configure-pi.sh (Pi). Single source of truth so the
# agents can never diverge on how an enabled addon's SKILL.md becomes a usable
# skill. Pure helpers: every root is passed in, no globals; the helpers that
# answer a question (provided, foreign, canonical paths) print, the rest are silent.

# Only when the resolver is not loaded yet: sourcing vault.sh (re)sets and
# exports VAULT_DIR, which would overwrite the vault a caller resolved itself
# (setup-skills.sh computes it for the checkout it was pointed at).
if ! declare -F vault_dir >/dev/null 2>&1; then
	# shellcheck source=vault.sh
	source "$(dirname "${BASH_SOURCE[0]}")/vault.sh"
fi

# A symlink is "ours" when it resolves into the brain's skill trees or an addon.
skilllib_is_brain_link() {
	local link="$1" target
	[ -L "$link" ] || return 1
	target="$(readlink "$link")"
	[[ "$target" == *"/system/skills/"* || "$target" == *"/local/skills/"* || "$target" == *"/vault/skills/"* || "$target" == *"/system/addons/"* || "$target" == *"/vault/addons/"* || "$target" == *"/local/addons/"* ]]
}

# skilllib_foreign_skills <skills-dir> [allow ...]: the entries in an agent's skills
# dir that agentBrain did not put there, one name per line. Ours is a brain link, an addon folder whose SKILL.md is a brain link, or
# a link into the brain's pi-config skills (Pi's own, linked by configure-pi.sh);
# anything else, a copied folder or a link into another tree, is foreign. Names in
# [allow] are skipped, as are dotfiles and plain files (not skills).
# pi-config is matched here and not in skilllib_is_brain_link on purpose: that one
# also decides what setup-skills.sh prunes, and must not claim Pi's links.
skilllib_foreign_skills() {
	local dir="$1" entry name a
	shift
	[ -d "$dir" ] || return 0
	for entry in "$dir"/*; do
		[ -d "$entry" ] || [ -L "$entry" ] || continue
		name="$(basename "$entry")"
		for a in "$@"; do [ "$a" = "$name" ] && continue 2; done
		skilllib_is_brain_link "$entry" && continue
		[ -L "$entry" ] && [[ "$(readlink "$entry")" == *"/pi-config/skills/"* ]] && continue
		[ -d "$entry" ] && skilllib_is_brain_link "$entry/SKILL.md" && continue
		printf '%s\n' "$name"
	done
}

# skilllib_provided_skills <state-root> <addons-roots>: the skill names that enabled
# add-ons install into agent dirs themselves, read from each manifest's `provides:`
# (space/comma-separated), one per line. <addons-roots> is colon-separated, like
# skilllib_sync_addon_skills. A registry pointer such as anthropic-skills follows its
# upstream instead of being linked by setup-skills.sh, so its skills are known, not
# foreign.
skilllib_provided_skills() {
	local state_root="$1" addons_roots="$2" roots=() r m id line name
	IFS=':' read -r -a roots <<< "$addons_roots"
	for r in "${roots[@]}"; do
		[ -n "$r" ] && [ -d "$r" ] || continue
		for m in "$r"/*/manifest.md; do
			[ -f "$m" ] || continue
			id="$(basename "$(dirname "$m")")"
			[ -f "$state_root/$id/enabled" ] || continue
			# Frontmatter only: the first block between --- lines.
			line="$(awk 'NR==1 && $0!="---"{exit} NR>1 && $0=="---"{exit} /^provides:/{sub(/^provides:[ \t]*/,""); print; exit}' "$m")"
			for name in $(printf '%s' "$line" | tr ',' ' '); do printf '%s\n' "$name"; done
		done
	done
}

# _skilllib_canon <path>: the one physical spelling of a path, so a vault
# reached through ~/agentBrain, through vault/ in a checkout and through its
# real directory compares equal; a path that does not exist (yet) only loses a
# trailing slash. CDPATH= keeps cd from printing.
_skilllib_canon() {
	local p head tail=""
	# A path that does not exist yet is resolved through its deepest existing ancestor:
	# on a fresh install <alias>/vault/addons is not there yet, and comparing it as text
	# leaves alias -> checkout -> vault -> the real vault unresolved, so the vault's own
	# state would look foreign.
	head="${1%/}"; [ -n "$head" ] || head="$1"
	while [ -n "$head" ] && [ ! -d "$head" ]; do
		tail="/${head##*/}$tail"
		case "$head" in */*) head="${head%/*}" ;; *) head="" ;; esac
	done
	# shellcheck disable=SC1007  # CDPATH= clears the variable for this one cd
	if [ -n "$head" ]; then p="$(CDPATH= cd -P "$head" 2>/dev/null && pwd -P)$tail"; else p="${1%/}"; fi
	# POSIX lets a leading // mean something else, so pwd -P keeps it; here it
	# is the same tree and must compare equal.
	case "$p" in //*) p="${p#/}" ;; esac
	printf '%s' "$p"
}

# skilllib_foreign_state_guard <dest_dir> <state_root>
#
# The prune loop in skilllib_sync_addon_skills removes every addon-skill link
# whose addon has no `enabled` marker in <state_root>. Handed a state root that
# is not the vault's (a test fixture, a sandbox) together with the real agent
# skill dirs, it therefore removes every addon skill from ~/.claude, ~/.copilot
# and ~/.pi at once. A foreign state
# may sync only into a sandbox: a destination inside AGENTBRAIN_HOME (when that
# is set and is not the login home) or a destination outside both the login
# home and $HOME. Everything else is refused loudly, so the mistake shows up in
# the test that makes it, not on the next doctor run. All paths are compared
# in their physical spelling. Returns 1 and explains when it refuses.
skilllib_foreign_state_guard() {
	local dest_dir="$1" state_root="$2"
	local vault state dest login_home home sandbox
	vault="$(_skilllib_canon "$(vault_dir)")"
	state="$(_skilllib_canon "$state_root")"
	case "$state" in "$vault"|"$vault"/*) return 0 ;; esac
	# A destination that does not exist holds nothing to prune, so it is only
	# normalised by text; an existing one is compared physically.
	dest="$(_skilllib_canon "$dest_dir")"
	# The login home from the passwd entry, so an overridden HOME cannot hide
	# the real one. The name is validated before it reaches eval.
	local user; user="$(id -un 2>/dev/null || true)"
	case "$user" in *[!A-Za-z0-9._-]*|'') user="" ;; esac
	if [ -n "$user" ]; then login_home="$(_skilllib_canon "$(eval "printf '%s' ~$user")")"; else login_home="/nonexistent"; fi
	home="$(_skilllib_canon "${HOME:-/nonexistent}")"
	if [ -n "${AGENTBRAIN_HOME:-}" ]; then
		sandbox="$(_skilllib_canon "$AGENTBRAIN_HOME")"
		# A sandbox is a tree that does not contain the login home:
		# AGENTBRAIN_HOME=/Users would otherwise qualify every real home. A
		# fixture that sets HOME and AGENTBRAIN_HOME to the same throwaway dir
		# is the normal test shape and stays allowed.
		case "$login_home" in "$sandbox"|"$sandbox"/*) sandbox="" ;; esac
		if [ -n "$sandbox" ]; then
			case "$dest" in "$sandbox"/*) return 0 ;; esac
		fi
	fi
	case "$dest" in
		"$login_home"/*|"$home"/*|"$login_home"|"$home")
			printf 'skills: refusing to sync %s\n  add-on state: %s\n  this vault:   %s\n  The state is not this vault'"'"'s (ADDONS_STATE?) and the destination is under the real home. Point AGENTBRAIN_HOME at a sandbox that contains the destination, or point the state at the vault.\n' "$dest_dir" "$state_root" "$vault" >&2
			return 1 ;;
	esac
	return 0
}

# skilllib_sync_addon_skills <dest_dir> <addons_roots> <state_root> <brain_root>
#   dest_dir     agent skills dir (e.g. ~/.claude/skills, ~/.pi/agent/skills)
#   addons_roots colon-separated add-on roots, e.g. "system/addons:vault/addons"
#   state_root   where enabled-markers live (<brain>/vault/addons or $ADDONS_STATE)
#   brain_root   symlink-target prefix (the stable brain alias)
#
# Links each ENABLED addon's SKILL.md into <dest_dir>/<id>/SKILL.md (the file, not
# the whole addon dir, so manifest/README/bin never leak in), and prunes any
# addon-skill link whose addon is now disabled or gone. Never clobbers a user's
# own (non-brain) skill of the same id. Idempotent.
#
# Every root comes in one call: with system/addons alone, a private addon in the
# vault would ship a SKILL.md that no agent ever sees. Calling this once per root
# does not work either: the prune loop removes any link whose addon is absent
# from the roots it was given, so a second call would delete what the first made.
skilllib_sync_addon_skills() {
	local dest_dir="$1" addons_roots="$2" state_root="$3" brain_root="$4"
	skilllib_foreign_state_guard "$dest_dir" "$state_root" || return 1
	mkdir -p "$dest_dir"

	local roots=() r
	IFS=':' read -r -a roots <<< "$addons_roots"

	local src id target
	for r in "${roots[@]}"; do
		[ -n "$r" ] && [ -d "$r" ] || continue
		for src in "$r"/*/; do
			[ -f "${src}SKILL.md" ] || continue
			id="$(basename "$src")"
			[ -f "$state_root/$id/enabled" ] || continue
			target="$dest_dir/$id/SKILL.md"
			# Present but not one of ours -> a user's own skill; hands off.
			if [ -e "$target" ] && ! skilllib_is_brain_link "$target"; then
				continue
			fi
			mkdir -p "$dest_dir/$id"
			# Link to the root it was actually found in: a fixed system/addons
			# target would dangle for an addon from any other root.
			ln -sfn "${src%/}/SKILL.md" "$target"
		done
	done

	# Prune addon-skill links whose addon was disabled or removed from every root.
	local entry skill name found
	for entry in "$dest_dir"/*/; do
		skill="${entry}SKILL.md"
		[ -L "$skill" ] || continue
		case "$(readlink "$skill")" in
			*"/system/addons/"* | *"/vault/addons/"* | *"/local/addons/"*) : ;;
			*) continue ;;
		esac
		name="$(basename "$entry")"
		found=0
		for r in "${roots[@]}"; do
			[ -n "$r" ] && [ -f "$r/$name/SKILL.md" ] && { found=1; break; }
		done
		if [ "$found" -eq 0 ] || [ ! -f "$state_root/$name/enabled" ]; then
			rm -f "$skill"
			rmdir "$entry" 2>/dev/null || true
		fi
	done
}


# skilllib_link_standalone_skills <dest_dir> <src_root> <label> <brain_root>
#   src_root   <brain>/system/skills or <brain>/vault/skills
#   label      "system/skills" or "vault/skills" (symlink-target path segment)
#   brain_root symlink-target prefix (the stable brain alias)
#
# Links every skill dir under <src_root> (that ships a SKILL.md) into
# <dest_dir>/<name> as a symlink to <brain_root>/<label>/<name>. Mirrors the
# Claude Code/Copilot wiring (setup-skills.sh) so every agent links the SAME
# standalone skills — no per-agent curated subset can silently drop a new skill.
# Never clobbers a user's own (non-brain) skill of the same name. Silent. Idempotent.
skilllib_link_standalone_skills() {
	local dest_dir="$1" src_root="$2" label="$3" brain_root="$4"
	[ -d "$src_root" ] || return 0
	mkdir -p "$dest_dir"
	local src name target
	for src in "$src_root"/*/; do
		[ -f "${src}SKILL.md" ] || continue
		name="$(basename "$src")"
		target="$dest_dir/$name"
		# Present but not one of ours -> a user's own skill; hands off.
		if [ -e "$target" ] && ! skilllib_is_brain_link "$target"; then
			continue
		fi
		ln -sfn "${brain_root}/${label}/${name}" "$target"
	done
}

# skilllib_vault_dir <brain_root> — use the shared vault resolver, including
# the explicit override used by relocated vaults and fixture tests.
skilllib_vault_dir() {
	vault_dir "$1"
}

# skilllib_prune_orphaned_skills <dest_dir> <brain_root>
#
# Removes standalone brain-skill symlinks whose source skill no longer exists in
# <brain_root>/system/skills or in the vault's skills/ (skilllib_vault_dir). A
# link may still point through the vault's former name, local/, so that spelling
# is recognised too. Addon-skill links live at <dest_dir>/<id>/SKILL.md (a dir,
# not a top-level symlink) and are pruned by skilllib_sync_addon_skills instead,
# so they are untouched here. Silent.
skilllib_prune_orphaned_skills() {
	local dest_dir="$1" brain_root="$2"
	[ -d "$dest_dir" ] || return 0
	local link name
	for link in "$dest_dir"/*; do
		[ -L "$link" ] || continue
		skilllib_is_brain_link "$link" || continue
		case "$(readlink "$link")" in
			*"/system/skills/"*|*"/local/skills/"*|*"/vault/skills/"*) : ;;
			*) continue ;;
		esac
		name="$(basename "$link")"
		if [ ! -f "$brain_root/system/skills/$name/SKILL.md" ] && [ ! -f "$(skilllib_vault_dir "$brain_root")/skills/$name/SKILL.md" ]; then
			rm -f "$link"
		fi
	done
}

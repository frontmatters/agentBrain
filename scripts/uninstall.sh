#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# uninstall.sh — Remove agentBrain pointers, symlinks, env vars.
# Safe: does NOT delete the checkout itself unless explicitly requested.

set -euo pipefail
# shellcheck disable=SC1091
. "$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)/installer/prompt-helper.sh"


# Tools (npm/node/bun) live in user-scoped installs — load them before probing.
# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/_toolpaths.sh"
# shellcheck source=lib/addons-path.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/addons-path.sh"
# shellcheck source=lib/agent-dirs.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/agent-dirs.sh"
# shellcheck source=scripts/agentbrain-pointer.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/agentbrain-pointer.sh"

VAULT="${VAULT:-$(cd "$(dirname "$0")/.." && pwd)}"
# Install base, mirroring setup.sh: pointers live under AGENTBRAIN_HOME (default $HOME).
# Keeping this symmetric is what lets uninstall actually remove what setup wrote.
AGENT_HOME="${AGENTBRAIN_HOME:-$HOME}"
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

# Flags: --yes auto-confirms the proceed prompts (headless/CI). Deleting the checkout
# always needs an explicit --delete-checkout (never folded into --yes — too destructive).
# --purge also removes vault/addons/<id>/ config dirs for enabled addons.
ASSUME_YES=false
DELETE_CHECKOUT=false
PURGE_ADDON_CONFIGS=false
for _arg in "$@"; do
	case "$_arg" in
	--yes | -y | --non-interactive) ASSUME_YES=true ;;
	--delete-checkout) DELETE_CHECKOUT=true ;;
	--purge) PURGE_ADDON_CONFIGS=true ;;
	-h | --help)
		cat <<'EOF'
agentBrain uninstall — remove agent connectors, Pi symlinks, the brain alias, and env vars.

Usage:
  ./scripts/uninstall.sh                  Interactive.
  ./scripts/uninstall.sh --yes            Non-interactive (auto-confirm; for CI/agents).
  ./scripts/uninstall.sh --purge          Also remove vault/addons/<id>/ config dirs.
  ./scripts/uninstall.sh --delete-checkout  Also delete the checkout (requires confirmation
                                          unless combined with --yes). The checkout is kept by default.

Environment:
  AGENTBRAIN_HOME=PATH   Install base to clean (default: $HOME) — match what setup used.
EOF
		exit 0
		;;
	esac
done

# confirm <prompt> — true on yes. With --yes, always true. Non-TTY without --yes: abort-safe false.
confirm() {
	if [ "$ASSUME_YES" = true ]; then return 0; fi
	if [ -t 0 ]; then
		ab_prompt_confirm --default no "$1"
		return
	fi
	return 1
}

REMOVED=0
SKIPPED=0

log_removed() {
	echo -e "${GREEN}Removed${NC}  $1"
	REMOVED=$((REMOVED + 1))
}
log_skip() {
	echo -e "${YELLOW}Skip${NC}    $1 (not found)"
	SKIPPED=$((SKIPPED + 1))
}
log_warn() {
	echo -e "${YELLOW}Warn${NC}    $1" >&2
}

# remove_pointer_block <file> — remove ONLY our pointer block from <file>: from
# the "## agentBrain" heading (or the legacy "# agentBrain" h1) up to the next
# "## " heading, preserving everything after the block. (The old sed '…,$d'
# wiped the rest of the file, including user content below our block.)
# A timestamped backup of the original file is kept next to it.
remove_pointer_block() {
	local file="$1" backup
	backup="${file}.agentbrain-uninstall-$(date +%Y%m%d-%H%M%S).bak"
	cp "$file" "$backup"
	agentbrain_pointer_strip "$file"

	# Nothing but whitespace left means the file held only our block: setup
	# created it. Removing it and its backup loses nothing of the user's.
	if ! grep -q '[^[:space:]]' "$file" 2>/dev/null; then
		rm -f "$file" "$backup"
		echo "          (removed: it held only the agentBrain block)"
		return 0
	fi
	echo "          (backup: ${backup})"
}

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "agentBrain uninstall"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Checkout: ${VAULT}"
echo ""
echo "This will remove agent pointers, Pi symlinks, and the VAULT env var."
echo "The checkout itself will NOT be deleted unless you explicitly choose to."
echo ""

# Suggest offboarding first if the vault has content.
# The vault the resolver names (AGENTBRAIN_VAULT or <checkout>/vault). A missing
# vault is zero notes, not a failed pipeline that ends the script silently.
# shellcheck source=scripts/lib/vault.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/lib/vault.sh"
LOCAL_COUNT=$({ find "${VAULT_DIR}/" -name "*.md" 2>/dev/null || true; } | wc -l | tr -d ' ')
if [[ "$LOCAL_COUNT" -gt 0 ]]; then
	echo "⚠️  You have ${LOCAL_COUNT} local files (preferences, projects, learnings)."
	echo "   Consider running 'bash scripts/offboard.sh' first to export them."
	echo ""
	confirm "Continue anyway?" || {
		echo "Aborted. Run offboard.sh first (or pass --yes to skip this prompt)."
		exit 0
	}
else
	confirm "Proceed with uninstall?" || {
		echo "Aborted. (Pass --yes to skip this prompt.)"
		exit 0
	}
fi

# ── 1. Remove agent pointers ─────────────────

# Claude — remove ONLY our block; anything the user wrote below it stays.
# Detection matches the removal pattern (^##? agentBrain), covering the legacy h1 marker too.
CLAUDE_MD="$(claude_rules_file)"
if [[ -f "$CLAUDE_MD" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$CLAUDE_MD" 2>/dev/null; then
	remove_pointer_block "$CLAUDE_MD"
	log_removed "Claude pointer (~/.claude/CLAUDE.md)"
elif [[ -f "$CLAUDE_MD" ]]; then
	log_skip "Claude pointer (marker not found)"
else
	log_skip "Claude (~/.claude/CLAUDE.md)"
fi

# Copilot / VS Code settings — legacy cleanup. Current setup writes NO settings key
# (Copilot reads instruction files, not settings; see setup-copilot.sh). Older versions
# wrote github.copilot.advanced.instructions — remove that if an agentBrain value lingers.
if [[ "$(uname)" = "Darwin" ]]; then
	VSCODE_CANDIDATES=(
		"$AGENT_HOME/Library/Application Support/Code/User/settings.json"
		"$AGENT_HOME/Library/Application Support/Code - Insiders/User/settings.json"
	)
else
	VSCODE_BASE="${XDG_CONFIG_HOME:-$AGENT_HOME/.config}"
	VSCODE_CANDIDATES=(
		"${VSCODE_BASE}/Code/User/settings.json"
		"${VSCODE_BASE}/Code - Insiders/User/settings.json"
	)
fi
for vsc_settings in "${VSCODE_CANDIDATES[@]}"; do
	if [[ -f "$vsc_settings" ]] && grep -q "agentBrain" "$vsc_settings" 2>/dev/null; then
		# Exit status is checked and stderr stays visible: a failed edit must warn,
		# never claim "Removed". VS Code settings.json is often JSONC (comments,
		# trailing commas), which strict json.load rejects — that case is caught
		# in Python and explained instead of silently skipped.
		if python3 - "$vsc_settings" <<'PY'
import json, sys
p = sys.argv[1]
try:
    with open(p) as f:
        cfg = json.load(f)
except json.JSONDecodeError as e:
    sys.stderr.write(
        f"cannot parse {p} as strict JSON (VS Code allows JSONC — comments/trailing commas): {e}\n")
    sys.exit(3)
adv = cfg.get('github.copilot.advanced')
if isinstance(adv, dict) and 'agentBrain' in str(adv.get('instructions', '')):
    adv.pop('instructions', None)
    if not adv:
        cfg.pop('github.copilot.advanced', None)
with open(p, 'w') as f:
    json.dump(cfg, f, indent=2)
    f.write('\n')
PY
		then
			log_removed "Copilot legacy setting ($vsc_settings)"
		else
			log_warn "Could not update $vsc_settings — remove the 'github.copilot.advanced.instructions' key manually."
		fi
		break
	fi
done

# Copilot CLI — pointer appended to ~/.copilot/copilot-instructions.md; remove only our block.
COPILOT_CLI_INSTRUCTIONS="$(copilot_instructions_file)"
if [[ -f "$COPILOT_CLI_INSTRUCTIONS" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$COPILOT_CLI_INSTRUCTIONS" 2>/dev/null; then
	remove_pointer_block "$COPILOT_CLI_INSTRUCTIONS"
	log_removed "Copilot CLI pointer (~/.copilot/copilot-instructions.md)"
else
	log_skip "Copilot CLI pointer"
fi

# Devin Desktop (formerly Windsurf): Devin Local, Cascade and historical paths.
for DEVIN_RULES in "$AGENT_HOME/.config/devin/AGENTS.md" \
  "$AGENT_HOME/.codeium/windsurf/memories/global_rules.md" \
  "$AGENT_HOME/.windsurf/memories/global_rules.md" \
  "$AGENT_HOME/.windsurf/global_rules.md"; do
	if [[ -f "$DEVIN_RULES" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$DEVIN_RULES" 2>/dev/null; then
		remove_pointer_block "$DEVIN_RULES"
		log_removed "Devin Desktop pointer ($DEVIN_RULES)"
	fi
done

# Remove our MCP entry from both Devin Local and the historic Windsurf config.
# Keep unrelated servers and keys; malformed JSON is left untouched with a warning.
for DEVIN_MCP in "$AGENT_HOME/.config/devin/mcp_config.json" "$AGENT_HOME/.codeium/windsurf/mcp_config.json"; do
	[[ -f "$DEVIN_MCP" ]] || continue
	if python3 - "$DEVIN_MCP" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
try:
    cfg = json.loads(p.read_text())
    servers = cfg.get('mcpServers', {})
    if not isinstance(servers, dict) or 'agentbrain' not in servers:
        sys.exit(3)
    del servers['agentbrain']
    p.write_text(json.dumps(cfg, indent=2) + '\n')
except (ValueError, OSError, AttributeError) as e:
    print(f'Cannot clean MCP config {p}: {e}', file=sys.stderr)
    sys.exit(1)
PY
	then log_removed "Devin Desktop MCP entry ($DEVIN_MCP)"
	else
		[[ "$?" == 3 ]] || log_warn "Could not update Devin Desktop MCP config ($DEVIN_MCP)"
	fi
done

# Cline — setup writes its OWN rules file (never the user's .clinerules); remove it.
CLINE_FILE="$AGENT_HOME/Documents/Cline/Rules/agentBrain.md"
if [[ -f "$CLINE_FILE" ]]; then
	rm -f "$CLINE_FILE"
	log_removed "Cline pointer (~/Documents/Cline/Rules/agentBrain.md)"
else
	log_skip "Cline pointer"
fi
# Legacy cleanup: an older setup wrote the pointer block into .clinerules itself.
# Remove only our block (up to the next "## " heading) — never truncate to EOF.
CLINE_LEGACY="$AGENT_HOME/Documents/Cline/Rules/.clinerules"
if [[ -f "$CLINE_LEGACY" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$CLINE_LEGACY" 2>/dev/null; then
	remove_pointer_block "$CLINE_LEGACY"
	# Drop the file if nothing but whitespace remains (the old setup wrote it whole).
	if [[ -f "$CLINE_LEGACY" ]] && ! grep -q '[^[:space:]]' "$CLINE_LEGACY" 2>/dev/null; then
		rm -f "$CLINE_LEGACY"
	fi
	log_removed "Cline legacy block (~/Documents/Cline/Rules/.clinerules)"
fi

# OpenCode — setup writes ~/.config/opencode/agentbrain-pointer.md and registers
# that path in the `instructions` array of ~/.config/opencode/opencode.json
# (matches setup-opencode.sh); remove both, symmetrically.
OPENCODE_DIR="$AGENT_HOME/.config/opencode"
OPENCODE_POINTER="$OPENCODE_DIR/agentbrain-pointer.md"
OPENCODE_JSON="$OPENCODE_DIR/opencode.json"
opencode_removed=false
if [[ -f "$OPENCODE_POINTER" ]]; then
	rm -f "$OPENCODE_POINTER"
	opencode_removed=true
fi
# The same read grants setup-opencode.sh adds: the brain alias and the vault's
# real directory, as absolute paths, only while they still say "allow".
OPENCODE_BRAIN="${BRAIN_ALIAS:-$AGENT_HOME/agentBrain}"
OPENCODE_VAULT_REAL="$(cd "$OPENCODE_BRAIN/vault" 2>/dev/null && pwd -P || true)"
if [[ -f "$OPENCODE_JSON" ]] && grep -qE "agentbrain-pointer.md|\"${OPENCODE_BRAIN}/\*\*\"" "$OPENCODE_JSON" 2>/dev/null; then
	if python3 - "$OPENCODE_JSON" "$OPENCODE_BRAIN" "$OPENCODE_VAULT_REAL" <<'PY'
import json, sys
p = sys.argv[1]
grants = [g.rstrip("/") + "/**" for g in sys.argv[2:4] if g]
with open(p) as f:
    cfg = json.load(f)
ins = cfg.get('instructions')
if isinstance(ins, list):
    ins = [i for i in ins if 'agentbrain-pointer.md' not in str(i)]
    if ins:
        cfg['instructions'] = ins
    else:
        cfg.pop('instructions', None)
perm = cfg.get('permission')
if isinstance(perm, dict) and isinstance(perm.get('external_directory'), dict):
    ext = perm['external_directory']
    for g in grants:
        if ext.get(g) == "allow":
            del ext[g]
    if not ext:
        perm.pop('external_directory')
    if not perm:
        cfg.pop('permission')
if not cfg:
    # only our instructions entry was in it: setup created the file
    import os
    os.remove(p)
    sys.exit(0)
with open(p, 'w') as f:
    json.dump(cfg, f, indent=2)
    f.write('\n')
PY
	then
		opencode_removed=true
	else
		log_warn "Could not update $OPENCODE_JSON — remove the agentbrain-pointer.md entry from 'instructions' manually."
	fi
fi
if [[ "$opencode_removed" == true ]]; then
	log_removed "OpenCode pointer (~/.config/opencode/agentbrain-pointer.md + instructions entry)"
else
	log_skip "OpenCode pointer"
fi
# Legacy cleanup: an older setup appended our block to system_prompt in
# ~/.opencode/opencode.json; truncate system_prompt at the agentBrain marker.
OPENCODE_LEGACY="$AGENT_HOME/.opencode/opencode.json"
if [[ -f "$OPENCODE_LEGACY" ]] && grep -q "agentBrain" "$OPENCODE_LEGACY" 2>/dev/null; then
	if python3 - "$OPENCODE_LEGACY" <<'PY'
import json, sys
p = sys.argv[1]
with open(p) as f:
    cfg = json.load(f)
sp = cfg.get('system_prompt', '')
i = sp.find('# agentBrain')
if i != -1:
    sp = sp[:i].rstrip()
    if sp:
        cfg['system_prompt'] = sp
    else:
        cfg.pop('system_prompt', None)
with open(p, 'w') as f:
    json.dump(cfg, f, indent=2)
    f.write('\n')
PY
	then
		log_removed "OpenCode legacy system_prompt block (~/.opencode/opencode.json)"
	else
		log_warn "Could not update $OPENCODE_LEGACY — remove the agentBrain block from 'system_prompt' manually."
	fi
fi

# Gemini CLI — remove only our block (same helper as the other pointer files).
GEMINI_MD="$(gemini_rules_file)"
if [[ -f "$GEMINI_MD" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$GEMINI_MD" 2>/dev/null; then
	remove_pointer_block "$GEMINI_MD"
	log_removed "Gemini CLI pointer (~/.gemini/GEMINI.md)"
else
	log_skip "Gemini CLI pointer"
fi

# Hermes — SOUL.md is the USER'S personality file: remove ONLY our block
# (from "## agentBrain" up to the next "## " heading or EOF), never the rest.
HERMES_SOUL="${HERMES_HOME:-$AGENT_HOME/.hermes}/SOUL.md"
if [[ -f "$HERMES_SOUL" ]] && grep -qE '^##? agentBrain|^<!-- agentBrain:begin -->' "$HERMES_SOUL" 2>/dev/null; then
	remove_pointer_block "$HERMES_SOUL"
	log_removed "Hermes pointer (~/.hermes/SOUL.md, rest of SOUL.md preserved)"
else
	log_skip "Hermes pointer"
fi

# Cursor — manual only
echo -e "${YELLOW}Manual${NC}  Cursor: remove agentBrain rules from Settings > Rules if added."

# ── 2. Remove Pi symlinks ──────────────────

PI_AGENT="$(pi_agent_dir)"
PI_LINKS=(
	"${PI_AGENT}/extensions"
	"${PI_AGENT}/skills"
	"${PI_AGENT}/AGENTS.md"
	"${PI_AGENT}/bin/pi"
)
# _link_is_ours <link> — true when the link points into THIS checkout, directly
# or through the brain alias. A link of the same name that points elsewhere
# (the user's own Pi config, another checkout) is not ours to remove.
VAULT_REAL="$(cd "$VAULT" && pwd -P)"
_link_is_ours() {
	local target resolved
	target="$(readlink "$1")"
	case "$target" in "$VAULT"/* | "$VAULT_REAL"/*) return 0 ;; esac
	resolved="$(realpath "$1" 2>/dev/null)" || return 1
	case "$resolved" in "$VAULT_REAL"/*) return 0 ;; esac
	return 1
}
for link in "${PI_LINKS[@]}"; do
	if [[ -L "$link" ]] && ! _link_is_ours "$link"; then
		echo -e "${YELLOW}Skip${NC}    Pi symlink $(basename "$link") points outside this checkout ($(readlink "$link")), left in place"
		SKIPPED=$((SKIPPED + 1))
	elif [[ -L "$link" ]]; then
		rm -f "$link"
		log_removed "Pi symlink: $(basename "$link")"
	elif [[ -e "$link" ]]; then
		echo -e "${YELLOW}Skip${NC}    $(basename "$link") (not a symlink, skipping)"
	else
		log_skip "Pi symlink: $(basename "$link")"
	fi
done

# Pi postinstall patch config
PI_PATCH_CONFIG="${PI_AGENT}/pi-postinstall-patch.json"
if [[ -f "$PI_PATCH_CONFIG" ]]; then
	rm -f "$PI_PATCH_CONFIG"
	log_removed "Pi postinstall patch config"
fi

# ── 1b. Remove active-brain alias + brain CLI (created by setup) ──

# Active-brain alias (~/agentBrain) — only if it's a symlink (never touch a real
# dir) AND it resolves to THIS checkout. An alias pointing at a sibling checkout
# (e.g. live while uninstalling dev) is that install's business — leave it.
BRAIN_ALIAS="$AGENT_HOME/agentBrain"
if [[ -L "$BRAIN_ALIAS" ]]; then
	alias_target="$(readlink "$BRAIN_ALIAS")"
	if [[ "$alias_target" == "$VAULT" ]]; then
		rm -f "$BRAIN_ALIAS"
		log_removed "Active-brain alias (${BRAIN_ALIAS})"
	else
		echo -e "${YELLOW}Skip${NC}    Active-brain alias points at another checkout (${alias_target}) — left in place"
		SKIPPED=$((SKIPPED + 1))
	fi
else
	log_skip "Active-brain alias"
fi

# brain CLI symlink — only if it resolves to THIS checkout's brain.sh.
for brain_bin in "$AGENT_HOME/bin/brain" "$AGENT_HOME/.local/bin/brain"; do
	if [[ -L "$brain_bin" ]]; then
		bin_target="$(readlink "$brain_bin")"
		if [[ "$bin_target" == "$VAULT/scripts/brain.sh" ]]; then
			rm -f "$brain_bin"
			log_removed "brain CLI (${brain_bin})"
		elif [[ "$bin_target" == *"brain.sh" ]]; then
			echo -e "${YELLOW}Skip${NC}    brain CLI (${brain_bin}) points at another checkout (${bin_target}) — left in place"
			SKIPPED=$((SKIPPED + 1))
		fi
	fi
done

# Brain skills installed into agents' native dirs (setup-skills.sh). Only remove symlinks
# that point into the brain's skill trees; never touch the user's own skills. The skill
# content itself lives in the brain (system/skills, vault/skills) and is preserved.
removed_skills=0
for skills_dir in "$(claude_skills_dir)" "$(copilot_skills_dir)"; do
	[[ -d "$skills_dir" ]] || continue
	for link in "$skills_dir"/*; do
		[[ -L "$link" ]] || continue
		tgt="$(readlink "$link")"
		if [[ "$tgt" == *"/system/skills/"* || "$tgt" == *"/local/skills/"* || "$tgt" == *"/vault/skills/"* ]]; then
			rm -f "$link"
			removed_skills=$((removed_skills + 1))
		fi
	done
	# Addon-provided skills are nested: <skills_dir>/<id>/SKILL.md -> .../system/addons/<id>/SKILL.md
	for entry in "$skills_dir"/*/; do
		skill="${entry}SKILL.md"
		[[ -L "$skill" ]] || continue
		if [[ "$(readlink "$skill")" == *"/system/addons/"* ]]; then
			rm -f "$skill"
			rmdir "$entry" 2>/dev/null || true
			removed_skills=$((removed_skills + 1))
		fi
	done
done
if [[ "$removed_skills" -gt 0 ]]; then
	log_removed "${removed_skills} brain skill symlink(s) from agent dirs"
else
	log_skip "brain skill symlinks"
fi

# ── 3. Remove agentBrain env vars from shell rc ─────────────────
# VAULT (written by setup) and AGENTBRAIN_LOCALE (written by onboarding).

for shell_rc in "$AGENT_HOME/.zshrc" "$AGENT_HOME/.bashrc"; do
	[[ -f "$shell_rc" ]] || continue
	for env_var in VAULT AGENTBRAIN_LOCALE; do
		if grep -q "^export ${env_var}=" "$shell_rc" 2>/dev/null; then
			sed -i.bak "/^export ${env_var}=/d" "$shell_rc"
			rm -f "${shell_rc}.bak"
			log_removed "${env_var} env var from ${shell_rc##*/}"
		fi
	done
done

# ── 4. Remove git hooks ─────────────────────

if git -C "$VAULT" config core.hooksPath &>/dev/null; then
	git -C "$VAULT" config --unset core.hooksPath
	log_removed "Git hooks path"
fi

# ── 4b. Addon teardown ──────────────────────
# Run each enabled addon's own uninstall.sh (if present) and remove enabled
# markers. With --purge also deletes vault/addons/<id>/ config dirs.

ENABLED_ADDONS=()
if [ -d "${VAULT}/vault/addons" ]; then
	for _marker in "${VAULT}/vault/addons"/*/enabled; do
		[ -f "$_marker" ] || continue
		ENABLED_ADDONS+=("$(basename "$(dirname "$_marker")")")
	done
fi

if [ "${#ENABLED_ADDONS[@]}" -gt 0 ]; then
	echo "Tearing down ${#ENABLED_ADDONS[@]} enabled addon(s)…"
	for _addon_id in "${ENABLED_ADDONS[@]}"; do
		# The ids came from $VAULT's state; resolve their scripts in that same brain.
		_addon_script="$(ADDONS_STATE="${VAULT}/vault/addons" ADDONS_REGISTRY="${VAULT}/system/addons" addon_dir "$_addon_id")/uninstall.sh"
		if [ -f "$_addon_script" ]; then
			bash "$_addon_script" 2>/dev/null || echo -e "${YELLOW}WARN${NC}  ${_addon_id}/uninstall.sh exited non-zero (continuing)" >&2
			log_removed "Addon ${_addon_id} (own uninstall.sh)"
		fi
		rm -f "${VAULT}/vault/addons/${_addon_id}/enabled"
		log_removed "Addon enabled marker: ${_addon_id}"
		if [ "$PURGE_ADDON_CONFIGS" = true ] && [ -d "${VAULT}/vault/addons/${_addon_id}" ]; then
			rm -rf "${VAULT}/vault/addons/${_addon_id}"
			log_removed "Addon config dir: vault/addons/${_addon_id}/ (--purge)"
		fi
	done
else
	log_skip "No enabled addons to tear down"
fi

# ── 4c. Background jobs (launchd on macOS, systemd --user on Linux/WSL) ─────
# Every job setup or an add-on installed: the daily loop, the LAN jobs, scheduled
# add-ons, the guards' watch, the agentBrain Harness login service and the
# agent-dashboard autostart. The owning script disables its own job first; a
# sweep then removes whatever is left under our prefixes (launchd: local.agentbrain.*,
# dev.agentbrain.*, com.agentbrain.*; systemd: agentbrain-*), so a job whose add-on
# was disabled or deleted does not outlive the install.
#
# launchctl and systemctl --user act on the real user session whatever HOME says,
# while AGENT_HOME may be a sandbox. So a job is only touched when its plist or
# unit file exists under AGENT_HOME. A job that is merely loaded is left alone: a
# run with HOME pointed at a throwaway dir would otherwise unload the real jobs.

_abh_autostart="${VAULT}/scripts/setup/setup-abh-autostart.sh"
_dashboard_bin="$(ADDONS_STATE="${VAULT}/vault/addons" ADDONS_REGISTRY="${VAULT}/system/addons" addon_dir agent-dashboard)/bin/agent-dashboard"

# _owned_disable <file-under-AGENT_HOME> <label-for-log> <command...>: run the
# owning script's disable when its job file is here; log once either way.
_owned_disable() {
	local file="$1" what="$2"; shift 2
	if [ -f "$file" ]; then
		AGENTBRAIN_HOME="$AGENT_HOME" "$@" >/dev/null 2>&1 || true
		log_removed "$what"
	fi
}

if [ "$(uname)" = "Darwin" ]; then
	_LA="${AGENT_HOME}/Library/LaunchAgents"
	_owned_disable "${_LA}/com.agentbrain.harness.web.plist" "launchd job: com.agentbrain.harness.web" \
		bash "$_abh_autostart" disable
	[ -f "$_dashboard_bin" ] && _owned_disable "${_LA}/com.agentbrain.agent-dashboard.plist" \
		"launchd job: com.agentbrain.agent-dashboard" bash "$_dashboard_bin" autostart disable
	_owned_disable "${_LA}/dev.agentbrain.loop.plist" "launchd job: dev.agentbrain.loop" \
		bash "${VAULT}/scripts/setup/setup-launchd-loop.sh" --uninstall

	# Per-addon scheduled jobs through their own script; it knows the label.
	for _addon_plist in "${_LA}"/local.agentbrain.*.plist; do
		[ -f "$_addon_plist" ] || continue
		_addon_label="$(basename "$_addon_plist" .plist)"
		_owned_disable "$_addon_plist" "launchd job: ${_addon_label}" \
			bash "${VAULT}/scripts/setup/setup-addon-launchd.sh" uninstall "${_addon_label#local.agentbrain.}"
	done

	# Sweep: the LAN jobs (setup-launchd-lan.sh), the guards' watch, and anything an
	# owner script above could not remove (an add-on that no longer exists).
	for _plist in "${_LA}"/local.agentbrain.*.plist "${_LA}"/dev.agentbrain.*.plist "${_LA}"/com.agentbrain.*.plist; do
		[ -f "$_plist" ] || continue
		_label="$(basename "$_plist" .plist)"
		launchctl bootout "gui/$(id -u)/${_label}" 2>/dev/null || true
		rm -f "$_plist"
		log_removed "launchd job: ${_label}"
	done
elif [ "$(uname)" = "Linux" ]; then
	# shellcheck source=lib/systemd-user.sh
	. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/systemd-user.sh"
	_UD="$(AGENTBRAIN_HOME="$AGENT_HOME" sdu_unit_dir)"
	_owned_disable "${_UD}/agentbrain-harness-web.service" "systemd unit: agentbrain-harness-web" \
		bash "$_abh_autostart" disable
	[ -f "$_dashboard_bin" ] && _owned_disable "${_UD}/agentbrain-agent-dashboard.service" \
		"systemd unit: agentbrain-agent-dashboard" bash "$_dashboard_bin" autostart disable
	_owned_disable "${_UD}/agentbrain-loop.timer" "systemd unit: agentbrain-loop" \
		bash "${VAULT}/scripts/setup/setup-launchd-loop.sh" --uninstall
	for _timer in "${_UD}"/agentbrain-addon-*.timer; do
		[ -f "$_timer" ] || continue
		_unit="$(basename "$_timer" .timer)"
		_owned_disable "$_timer" "systemd unit: ${_unit}" \
			bash "${VAULT}/scripts/setup/setup-addon-launchd.sh" uninstall "${_unit#agentbrain-addon-}"
	done
	# Sweep: the guards' watch and anything left (sdu_remove disables, stops, deletes).
	for _f in "${_UD}"/agentbrain-*.service "${_UD}"/agentbrain-*.timer; do
		[ -f "$_f" ] || continue
		_unit="$(basename "${_f%.*}")"
		AGENTBRAIN_HOME="$AGENT_HOME" sdu_remove "$_unit" >/dev/null
		log_removed "systemd unit: ${_unit}"
	done
fi

# ── 5. Summary ──────────────────────────────

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Uninstall summary"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  Removed: ${REMOVED}"
echo "  Skipped: ${SKIPPED}"
echo "  Checkout preserved: ${VAULT}"
echo ""
echo "  Left in place (uninstall never touches data or shared tooling):"
echo "    - Private vault:     ~/.agentBrain/vault (your knowledge, when vault/ links to it)"
echo "    - Shared scope:      ~/.agentBrain/shared + its git remote (setup-shared-vault.sh)"
echo "    - Pi npm package:    @earendil-works/pi-coding-agent (npm uninstall -g to remove)"
echo "    - Runtimes:          nvm / bun / uv (install-prerequisites.sh)"
echo "    - Keychain entries:  pi-agent keychain and API keys (macOS Keychain)"
echo "    - Update config:     vault/update/ (channel + auto_update settings)"
echo ""

# ── 5b. The vault alias symlink ─────────────

# An older install may still carry local/ as an alias of vault/. Only ever
# remove OUR symlink: a real directory named local is somebody's data. The
# vault/ link itself stays: it is the way to the knowledge, which uninstall
# never touches.
LOCAL_ALIAS="${VAULT}/local"
if [ -L "$LOCAL_ALIAS" ] && [ "$(readlink "$LOCAL_ALIAS")" = "vault" ]; then
	rm -f "$LOCAL_ALIAS"
	echo -e "${GREEN}Removed${NC} local/ alias symlink (vault/ untouched)"
elif [ -e "$LOCAL_ALIAS" ]; then
	echo "  local/ exists but is not our alias symlink — left alone."
fi

echo ""

# ── 6. Optional checkout removal ─────────────

# Deleting the checkout requires the explicit --delete-checkout flag (never implied by
# --yes). Even then, confirm once unless --yes was also given.
if [[ "$DELETE_CHECKOUT" == true ]] && confirm "Delete the checkout at ${VAULT}? This cannot be undone."; then
	rm -rf "$VAULT"
	echo -e "${RED}Deleted${NC}  checkout: ${VAULT}"
else
	echo "Checkout preserved at: ${VAULT}"
	[[ "$DELETE_CHECKOUT" != true ]] && echo "  (pass --delete-checkout to remove it too)"
fi

echo ""
echo "Done. Re-run 'bash scripts/setup/setup.sh' to reinstall if needed."

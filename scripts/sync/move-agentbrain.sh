#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# move-agentbrain.sh — Safely move agentBrain to a new location.
# Updates all pointers, symlinks, env vars, and absolute paths.

set -euo pipefail
# shellcheck disable=SC1091
. "$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)/installer/prompt-helper.sh"


VAULT="${VAULT:-$(cd "$(dirname "$0")/../.." && pwd)}"
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

if [[ $# -lt 1 ]]; then
	echo "Usage: scripts/sync/move-agentbrain.sh <NEW_ABSOLUTE_PATH>"
	echo ""
	echo "Example: scripts/sync/move-agentbrain.sh /Volumes/SSD2/agentBrain"
	exit 1
fi

NEW_VAULT="${1%/}"

if [[ -e "$NEW_VAULT" ]]; then
	echo "ERROR: target already exists: $NEW_VAULT" >&2
	exit 1
fi

if [[ ! -f "${VAULT}/brain.json" ]]; then
	echo "ERROR: brain.json not found at ${VAULT}. Is this agentBrain?" >&2
	exit 1
fi

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "agentBrain move"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  From: ${VAULT}"
echo "  To:   ${NEW_VAULT}"
echo ""
# ab_prompt_confirm answers through its exit status and sets no REPLY: test its
# status inside the if, so a "no" aborts cleanly instead of tripping set -e.
if ! ab_prompt_confirm --default no "Proceed?"; then
	echo
	echo "Aborted."
	exit 0
fi
echo

# ── 1. Backup ───────────────────────────────

BACKUP="${VAULT}-backup-$(date +%Y%m%d-%H%M%S)"
echo -e "${YELLOW}Backup${NC}   → ${BACKUP}"
# cp -Rp preserves symlinks, modes and timestamps without requiring rsync on CI.
cp -Rp "$VAULT" "$BACKUP"

# ── 2. Move ─────────────────────────────────

echo "Moving..."
mkdir -p "$(dirname "$NEW_VAULT")"
mv "$VAULT" "$NEW_VAULT"

# ── 3. Update paths inside the repo ─────────

echo "Updating internal paths..."
OLD_ESC="$(printf '%s' "$VAULT" | sed 's/[\/&]/\\&/g')"
NEW_ESC="$(printf '%s' "$NEW_VAULT" | sed 's/[\/&]/\\&/g')"

INTERNAL_FILES=(
	"$NEW_VAULT/brain.json"
)
for f in "${INTERNAL_FILES[@]}"; do
	if [[ -f "$f" ]]; then
		sed -i.bak "s|${OLD_ESC}|${NEW_ESC}|g" "$f"
		rm -f "${f}.bak"
	fi
done

# ── 4. Update agent pointers ────────────────

update_pointer() {
	local file="$1"
	if [[ ! -f "$file" ]]; then
		return
	fi
	if grep -q "$VAULT" "$file" 2>/dev/null; then
		sed -i.bak "s|${OLD_ESC}|${NEW_ESC}|g" "$file"
		rm -f "${file}.bak"
		echo -e "${GREEN}Updated${NC}  $(basename "$file")"
	fi
}

# Claude
update_pointer "$HOME/.claude/CLAUDE.md"

# Devin Desktop (formerly Windsurf)
update_pointer "$HOME/.config/devin/AGENTS.md"
update_pointer "$HOME/.codeium/windsurf/memories/global_rules.md"

# Cline
update_pointer "$HOME/Documents/Cline/Rules/.clinerules"

# Hermes
update_pointer "${HERMES_HOME:-$HOME/.hermes}/SOUL.md"

# Gemini CLI
update_pointer "$HOME/.gemini/GEMINI.md"

# OpenCode
if [[ -f "$HOME/.config/opencode/opencode.json" ]] && grep -q "$VAULT" "$HOME/.config/opencode/opencode.json" 2>/dev/null; then
	python3 -c "
import json
with open('$HOME/.config/opencode/opencode.json') as f:
    cfg = json.load(f)
instructions = cfg.get('instructions', [])
cfg['instructions'] = [i.replace('$VAULT', '$NEW_VAULT') for i in instructions]
with open('$HOME/.config/opencode/opencode.json', 'w') as f:
    json.dump(cfg, f, indent=2)
" 2>/dev/null
	echo -e "${GREEN}Updated${NC}  opencode.json"
fi

# Copilot / VS Code: settings and the Copilot instruction file in each User dir.
# editor_user_dir is the one source for where that dir is (on WSL the Windows
# one, %APPDATA%, when it exists); off macOS the Linux dir is checked as well,
# for an editor installed inside WSL.
# shellcheck source=scripts/lib/editors.sh
. "$NEW_VAULT/scripts/lib/editors.sh"
VSCODE_DIRS=()
for _ed in vscode vscode-insiders; do
	_d="$(editor_user_dir "$_ed")" && VSCODE_DIRS+=("$_d")
done
if [[ "$(uname)" != "Darwin" ]]; then
	VSCODE_DIRS+=("${XDG_CONFIG_HOME:-$HOME/.config}/Code/User" "${XDG_CONFIG_HOME:-$HOME/.config}/Code - Insiders/User")
fi
for _d in "${VSCODE_DIRS[@]}"; do
	update_pointer "$_d/settings.json"
	update_pointer "$_d/prompts/agentBrain.instructions.md"
done

# ── 5. Update Pi symlinks ───────────────────

echo "Updating Pi symlinks..."
PI_AGENT="$HOME/.pi/agent"
PI_RELINK=(
	"extensions"
	"skills"
	"AGENTS.md"
)
for link_name in "${PI_RELINK[@]}"; do
	link="${PI_AGENT}/${link_name}"
	if [[ -L "$link" ]]; then
		current_target="$(readlink "$link")"
		new_target="${current_target//$VAULT/$NEW_VAULT}"
		if [[ "$current_target" != "$new_target" ]]; then
			ln -sf "$new_target" "$link"
			echo -e "${GREEN}Relinked${NC} ${link_name}"
		fi
	fi
done

# bin/pi is a file, not a dir symlink
PI_BIN="${PI_AGENT}/bin/pi"
if [[ -L "$PI_BIN" ]]; then
	current_target="$(readlink "$PI_BIN")"
	new_target="${current_target//$VAULT/$NEW_VAULT}"
	if [[ "$current_target" != "$new_target" ]]; then
		ln -sf "$new_target" "$PI_BIN"
		echo -e "${GREEN}Relinked${NC} bin/pi"
	fi
fi

# ── 6. Relink installed CLI commands ────────
# Source from the moved checkout: the old source path no longer exists.
# shellcheck source=scripts/lib/cli-links.sh
. "$NEW_VAULT/scripts/lib/cli-links.sh"
brain_cli_move "$VAULT" "$NEW_VAULT"

# ── 7. Update VAULT env var ─────────────────

SHELL_RC=""
if [[ -f "$HOME/.zshrc" ]] && grep -q "export VAULT=" "$HOME/.zshrc" 2>/dev/null; then
	SHELL_RC="$HOME/.zshrc"
elif [[ -f "$HOME/.bashrc" ]] && grep -q "export VAULT=" "$HOME/.bashrc" 2>/dev/null; then
	SHELL_RC="$HOME/.bashrc"
fi

if [[ -n "$SHELL_RC" ]]; then
	sed -i.bak "s|export VAULT=.*|export VAULT=\"${NEW_VAULT}\"|g" "$SHELL_RC"
	rm -f "${SHELL_RC}.bak"
	echo -e "${GREEN}Updated${NC}  VAULT in ${SHELL_RC##*/}"
fi

# ── 8. Restore git hooks ────────────────────

if [[ -d "${NEW_VAULT}/.githooks" ]]; then
	git -C "$NEW_VAULT" config core.hooksPath .githooks
	echo -e "${GREEN}Restored${NC} git hooks"
fi

# ── 9. Validate ─────────────────────────────

echo ""
echo "Running doctor..."
# --user: the install check, which an installed release can run (the full
# doctor needs the source checkout). A red doctor is reported, not fatal: the
# move is done and the summary below still names the backup.
VAULT="$NEW_VAULT" bash "${NEW_VAULT}/scripts/checks/doctor.sh" --user --summary ||
	echo -e "${YELLOW}Doctor reported problems${NC}: run 'brain doctor' after reloading your shell"

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Move complete"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  New location: ${NEW_VAULT}"
echo "  Backup at:    ${BACKUP}"
echo ""
echo "  Next steps:"
echo "    1. Reload your shell: source ${SHELL_RC:-~/.zshrc}"
echo "    2. Restart Pi if it was running"
echo "    3. Delete backup when confirmed: rm -rf ${BACKUP}"

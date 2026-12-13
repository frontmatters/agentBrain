#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# setup-cursor.sh — Guide Cursor integration.
#
# Why this prints guidance instead of writing a setting:
# Cursor does not run the Copilot extension, so `github.copilot.*` keys in Cursor's
# settings.json are a no-op. Cursor reads its own Rules — User Rules (Settings > Rules,
# stored in an app-internal DB, not reliably scriptable) or project rules
# (`.cursor/rules/*.mdc` / legacy `.cursorrules`). We point the user at those instead
# of mutating a settings key the tool ignores.
# Safe to re-run (no state).

set -euo pipefail

VAULT="${VAULT:-$(cd "$(dirname "$0")/../.." && pwd)}"
AGENT_HOME="${AGENTBRAIN_HOME:-$HOME}"
BRAIN="${BRAIN_ALIAS:-$AGENT_HOME/agentBrain}"

CYAN='\033[0;36m'
NC='\033[0m'

LIB="$(cd "$(dirname "$0")/../lib" && pwd)"
# shellcheck source=../lib/editors.sh
. "$LIB/editors.sh"
# shellcheck source=../lib/windows.sh
. "$LIB/windows.sh"

# WSL: Cursor installed on Windows keeps its settings in %APPDATA%\Cursor and
# its extensions and global mcp.json in %USERPROFILE%\.cursor (the two dirs
# Cursor's forum names for moving an install). Either one means it is there,
# even when its CLI never reached the interop PATH.
windows_cursor=""
if win_available; then
	if [ -d "$(win_appdata)/Cursor/User" ] || [ -d "$(win_home)/.cursor" ] \
		|| _editor_cli_windows cursor cursor >/dev/null 2>&1; then
		windows_cursor="$(win_to_windows "$(win_appdata)/Cursor" 2>/dev/null || true)"
		[ -n "$windows_cursor" ] || windows_cursor='%APPDATA%\Cursor'
	fi
fi

# Cursor not found → exit 2 (not applicable). The runner groups all such skips into one line.
if [ -z "$windows_cursor" ] && ! editor_cli cursor >/dev/null 2>&1 \
	&& [ ! -d "$AGENT_HOME/Library/Application Support/Cursor/User" ] \
	&& [ ! -d "$AGENT_HOME/.config/Cursor/User" ]; then
	exit 2
fi

echo -e "${CYAN}Cursor — manual step${NC} (Cursor uses its own Rules, not Copilot settings)"
echo "  • Global: Settings > Rules > User Rules — add a thin pointer to ${BRAIN}/system/rules.md"
echo "  • Per project: a .cursor/rules/agentBrain.mdc (or legacy .cursorrules) with the same pointer."
if [ -n "$windows_cursor" ]; then
	echo "  • Windows: Cursor runs on the Windows side (${windows_cursor}). Open your repos through"
	echo "    its WSL remote so project rules and the brain path (${BRAIN}) resolve inside WSL."
fi
echo "  Details: ${VAULT}/system/agent-config/cursor.md"

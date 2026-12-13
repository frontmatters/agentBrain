#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/editors.sh -- find the VS Code family editors on this machine. Sourceable,
# no side effects on source.
#
# Why this is not platform_has: that helper answers "is the binary on PATH",
# which is the wrong question for a GUI editor. On macOS, VS Code ships its
# `code` CLI INSIDE the app bundle and only puts it on PATH once the user runs
# "Shell Command: Install 'code' command in PATH" from the palette. Checking
# PATH alone reported "VS Code not installed" on a machine that had it, and
# sent the user off to download what they already had.
#
# It also answers a second question PATH cannot: WHICH editor. Cursor ships a
# `code` binary of its own, so `command -v code` can succeed while pointing at
# a different editor than the row said. A machine can carry several at once.
#
# API:
#   editor_flavors            one line per detected editor: id|label|cli|marketplace
#   editor_cli <id>           absolute path to that editor's CLI, empty if absent
#   editor_label <id>         human label
#   editor_marketplace <id>   "microsoft" or "openvsx"
#   editor_user_dir <id>      the editor's User settings dir on this OS (it need
#                             not exist); empty for an editor without one here
#
# The marketplace field matters for extension rows: VSCodium pulls from Open VSX,
# which does not carry every extension the Microsoft marketplace does.

# id:label:cli-name:app-bundle:marketplace
_EDITOR_TABLE='vscode:Visual Studio Code:code:Visual Studio Code:microsoft
vscode-insiders:VS Code Insiders:code-insiders:Visual Studio Code - Insiders:microsoft
vscodium:VSCodium:codium:VSCodium:openvsx
cursor:Cursor:cursor:Cursor:microsoft
devin:Devin Desktop:devin:Devin:microsoft'

# Editors outside the VS Code family. They take no extensions through this
# menu, so they carry no marketplace: they exist here only so that "which
# editor do you use" has one implementation instead of two (the onboarding
# wizard reads the answer instead of repeating the probes in Python).
# id:label:cli-name:app-bundle
_EDITOR_OTHER_TABLE='zed:Zed:zed:Zed
neovim:Neovim / Vim:nvim:'

# Preferred editor for the "which editor do you use" question, as a label.
# Order is deliberate and matches what the wizard did before this was shared:
# Cursor wins over VS Code, because someone running both usually means Cursor.
# PATH is checked for every candidate before any app bundle, so a linked CLI
# beats an installed-but-unlinked editor.
editor_detect_preferred() {
	local id label cli app _mk
	_editor_prime_windows
	for id in cursor vscode zed neovim vscodium vscode-insiders devin; do
		if label="$(editor_label "$id" 2>/dev/null)"; then
			cli="$(_editor_cli_name "$id")"
			[ -n "$cli" ] && command -v "$cli" >/dev/null 2>&1 && { printf '%s\n' "$label"; return 0; }
		fi
	done
	# No CLI anywhere: fall back to an installed app bundle, same order.
	for id in cursor vscode zed vscodium vscode-insiders devin; do
		if editor_cli "$id" >/dev/null 2>&1; then
			editor_label "$id"
			return 0
		fi
	done
	return 1
}

# Loops below probe each editor in a subshell; resolve the Windows profile once
# up front so they do not each start cmd.exe. A no-op off WSL.
_editor_prime_windows() {
	# shellcheck source=./windows.sh
	. "$_EDITORS_LIB_DIR/windows.sh"
	win_available && win_env_prime
	return 0
}

# CLI NAME (not path) for an id, across both tables.
_editor_cli_name() {
	local want="$1" id _l cli _a _m
	while IFS=: read -r id _l cli _a _m; do
		[ "$id" = "$want" ] && { printf '%s\n' "$cli"; return 0; }
	done <<EOF
$_EDITOR_TABLE
$_EDITOR_OTHER_TABLE
EOF
	return 1
}

_EDITORS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# App bundles live in /Applications on macOS only. Asked through uname so a
# test can say "Linux" on a Mac that has the real apps installed.
_editor_is_macos() { [ "$(uname -s)" = Darwin ]; }

# Where the Windows installers put each editor's CLI, relative to
# %LOCALAPPDATA%\Programs (user installer) or %ProgramFiles% (system installer).
# The VS Code family ships a POSIX `bin/<cli>` script next to the .cmd, and that
# script runs from WSL.
_editor_win_paths() {
	case "$1" in
		vscode)          echo "Microsoft VS Code/bin/code" ;;
		vscode-insiders) echo "Microsoft VS Code Insiders/bin/code-insiders" ;;
		vscodium)        echo "VSCodium/bin/codium" ;;
		cursor)          echo "cursor/resources/app/bin/cursor" ;;
	esac
}

# WSL: an editor installed on the Windows side. Its CLI reaches the interop PATH
# only when the installer's "add to PATH" box was ticked and WSL appends the
# Windows PATH, so look in the install dirs too.
_editor_cli_windows() {
	local id="$1" cli="$2" rel
	# shellcheck source=./windows.sh
	. "$_EDITORS_LIB_DIR/windows.sh"
	win_available || return 1
	win_exe "$cli" && return 0
	rel="$(_editor_win_paths "$id")"
	[ -n "$rel" ] || return 1
	win_find_app "$rel"
}

# Resolve one editor's CLI: PATH first, then inside the macOS app bundle, then
# (WSL) the Windows-side install.
editor_cli() {
	local want="$1" id label cli app _mk
	while IFS=: read -r id label cli app _mk; do
		[ "$id" = "$want" ] || continue
		if [ "$id" = devin ]; then
			if [ -d /Applications/Devin.app ]; then printf '%s\n' /Applications/Devin.app; return 0; fi
			if [ -d "${AGENTBRAIN_HOME:-$HOME}/.config/devin" ] || [ -d "${AGENTBRAIN_HOME:-$HOME}/.devin" ]; then
				printf '%s\n' "${AGENTBRAIN_HOME:-$HOME}/.config/devin"; return 0
			fi
			return 1
		fi
		if command -v "$cli" >/dev/null 2>&1; then
			command -v "$cli"
			return 0
		fi
		if _editor_is_macos; then
			# macOS: the CLI lives in the bundle whether or not it was linked.
			local bundled="/Applications/$app.app/Contents/Resources/app/bin/$cli"
			if [ -x "$bundled" ]; then
				printf '%s\n' "$bundled"
				return 0
			fi
			# Editors outside the VS Code family put their CLI elsewhere in the
			# bundle (Zed: Contents/MacOS/cli). Treat the app itself as proof the
			# editor is installed; nothing here installs extensions into them.
			if [ -n "$app" ] && [ -d "/Applications/$app.app" ]; then
				printf '%s\n' "/Applications/$app.app"
				return 0
			fi
		fi
		if _editor_cli_windows "$id" "$cli"; then return 0; fi
	done <<EOF
$_EDITOR_TABLE
$_EDITOR_OTHER_TABLE
EOF
	return 1
}

editor_label() {
	local want="$1" id label _c _a _m
	while IFS=: read -r id label _c _a _m; do
		[ "$id" = "$want" ] && { printf '%s\n' "$label"; return 0; }
	done <<EOF
$_EDITOR_TABLE
$_EDITOR_OTHER_TABLE
EOF
	return 1
}

editor_marketplace() {
	local want="$1" id _l _c _a mk
	while IFS=: read -r id _l _c _a mk; do
		[ "$id" = "$want" ] && { printf '%s\n' "$mk"; return 0; }
	done <<EOF
$_EDITOR_TABLE
EOF
	return 1
}

# The User dir is where settings.json and prompts/ live. Its parent is named
# after the product, not the CLI, and sits under Application Support on macOS
# and under XDG_CONFIG_HOME (~/.config) elsewhere. Printing the macOS path on
# Linux sent people to a directory that cannot exist there.
editor_user_dir() {
	local name base home="${AGENTBRAIN_HOME:-$HOME}"
	case "$1" in
		vscode)          name="Code" ;;
		vscode-insiders) name="Code - Insiders" ;;
		vscodium)        name="VSCodium" ;;
		cursor)          name="Cursor" ;;
		*) return 1 ;;
	esac
	case "$(uname -s)" in
		Darwin) base="$home/Library/Application Support" ;;
		*)
			base="${XDG_CONFIG_HOME:-$home/.config}"
			# WSL: the editor usually runs on Windows (Remote - WSL) and reads its
			# User dir from %APPDATA%; that one wins when it exists.
			declare -f platform_flavor >/dev/null 2>&1 || . "$_EDITORS_LIB_DIR/platform.sh"
			if [ "$(platform_flavor)" = wsl ]; then
				# shellcheck source=./windows.sh
				. "$_EDITORS_LIB_DIR/windows.sh"
				local wa
				if wa="$(win_appdata)" && [ -d "$wa/$name/User" ]; then
					printf '%s\n' "$wa/$name/User"; return 0
				fi
			fi ;;
	esac
	printf '%s\n' "$base/$name/User"
}

# One line per editor present: id|label|cli|marketplace
editor_flavors() {
	local id label _c _a mk cli
	_editor_prime_windows
	while IFS=: read -r id label _c _a mk; do
		cli="$(editor_cli "$id")" || continue
		printf '%s|%s|%s|%s\n' "$id" "$label" "$cli" "$mk"
	done <<EOF
$_EDITOR_TABLE
EOF
}

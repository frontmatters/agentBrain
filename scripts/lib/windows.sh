#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# lib/windows.sh -- the Windows side, seen from WSL. Sourceable, no side effects
# on source. Also executable, so a non-shell caller (the MCP register in
# TypeScript) asks the same code instead of growing a second copy:
#   bash scripts/lib/windows.sh home|appdata|localappdata|programfiles|to-windows <path>
#
# agentBrain has no native Windows code. It runs inside WSL2 and reaches the
# Windows side only through interop: *.exe on the PATH, the /mnt/<drive> mounts,
# and wslpath. Every Windows-side probe goes through this file, so there is one
# place that knows how a Windows profile maps to a WSL path.
#
# Everything here answers "no" (exit 1, empty output) off WSL, and when interop
# is switched off, so callers can probe unconditionally.
#
# API:
#   win_available               exit 0 when this is WSL with interop reachable
#   win_home                    %USERPROFILE% as a WSL path (/mnt/c/Users/<u>)
#   win_appdata                 %APPDATA% as a WSL path
#   win_localappdata            %LOCALAPPDATA% as a WSL path
#   win_programfiles            %ProgramFiles% as a WSL path
#   win_env_prime               resolve and export the above once, for loops
#   win_exe <name>              absolute path of <name>.exe on the interop PATH
#   win_find_app <rel>...       first existing <rel> under the per-user and the
#                               machine-wide program dirs, as a WSL path
#   win_to_windows <wsl-path>   wslpath -w
#   win_open_uri <uri>          hand a URI to the Windows shell (protocol handlers)
#   win_obsidian_open <dir>     open a WSL dir as a vault in Windows Obsidian
#
# Overrides (tests, and a cache for subshells): AGENTBRAIN_WIN_HOME,
# AGENTBRAIN_WIN_PROGRAMFILES. When set they are trusted as is.

_WINDOWS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

win_available() {
	if ! declare -f platform_flavor >/dev/null 2>&1; then
		# shellcheck source=./platform.sh
		. "$_WINDOWS_LIB_DIR/platform.sh"
	fi
	[ "$(platform_flavor)" = wsl ] || return 1
	command -v cmd.exe >/dev/null 2>&1 || return 1
	command -v wslpath >/dev/null 2>&1
}

# One Windows environment variable, raw (C:\...). cmd.exe is started from a
# Windows directory: from a Linux cwd it prints "UNC paths are not supported"
# and falls back to C:\Windows, which is harmless but noisy. /d skips AutoRun
# scripts, whose output would end up in the value. An unset variable comes back
# as the literal %NAME%, which is treated as absent.
_win_env_raw() {
	local name="$1" v
	v="$(cd /mnt/c 2>/dev/null || cd /; cmd.exe /d /c "echo %${name}%" 2>/dev/null | tr -d '\r')" || return 1
	v="${v%%$'\n'*}"
	case "$v" in ""|"%${name}%") return 1 ;; esac
	printf '%s\n' "$v"
}

_win_env_path() {
	local raw p
	raw="$(_win_env_raw "$1")" || return 1
	p="$(wslpath -u "$raw" 2>/dev/null)" || return 1
	[ -n "$p" ] && [ -d "$p" ] || return 1
	printf '%s\n' "$p"
}

win_home() {
	if [ -n "${AGENTBRAIN_WIN_HOME:-}" ]; then printf '%s\n' "$AGENTBRAIN_WIN_HOME"; return 0; fi
	win_available || return 1
	_win_env_path USERPROFILE
}

# Roaming and Local are derived from the profile instead of asking cmd.exe
# again: every interop call costs a Windows process start, and editor detection
# runs these in a loop. These are the default locations; a redirected AppData
# (roaming profiles on a domain) is not followed.
win_appdata() { local h; h="$(win_home)" || return 1; printf '%s\n' "$h/AppData/Roaming"; }
win_localappdata() { local h; h="$(win_home)" || return 1; printf '%s\n' "$h/AppData/Local"; }

win_programfiles() {
	if [ -n "${AGENTBRAIN_WIN_PROGRAMFILES:-}" ]; then printf '%s\n' "$AGENTBRAIN_WIN_PROGRAMFILES"; return 0; fi
	win_available || return 1
	_win_env_path ProgramFiles
}

# Resolve once and export, so the subshells of a detection loop reuse the
# answers instead of starting cmd.exe per probe. Silent and harmless off WSL.
win_env_prime() {
	local v
	if [ -z "${AGENTBRAIN_WIN_HOME:-}" ] && v="$(win_home)"; then export AGENTBRAIN_WIN_HOME="$v"; fi
	if [ -z "${AGENTBRAIN_WIN_PROGRAMFILES:-}" ] && v="$(win_programfiles)"; then export AGENTBRAIN_WIN_PROGRAMFILES="$v"; fi
	return 0
}

win_exe() {
	local name="${1%.exe}"
	[ -n "$name" ] || return 1
	win_available || return 1
	command -v "$name.exe" 2>/dev/null
}

# Windows installers put apps either per user (%LOCALAPPDATA%\Programs) or
# machine wide (%ProgramFiles%). Arguments are paths relative to those roots,
# with forward slashes. /mnt/c is case-insensitive, so the case need not match.
win_find_app() {
	local base rel
	for base in "$(win_localappdata 2>/dev/null)/Programs" "$(win_programfiles 2>/dev/null)"; do
		case "$base" in ""|/Programs) continue ;; esac
		for rel in "$@"; do
			if [ -e "$base/$rel" ]; then printf '%s\n' "$base/$rel"; return 0; fi
		done
	done
	return 1
}

win_to_windows() {
	command -v wslpath >/dev/null 2>&1 || return 1
	wslpath -w "$1" 2>/dev/null
}

# Percent-encode one URI component (RFC 3986 unreserved set kept).
win_uri_encode() {
	local s="$1" out="" c i v
	local LC_ALL=C
	for ((i = 0; i < ${#s}; i++)); do
		c="${s:i:1}"
		case "$c" in
			[a-zA-Z0-9._~-]) out+="$c" ;;
			# bash 3.2 sign-extends bytes above 0x7f; mask back to one byte.
			*) v="$(printf '%d' "'$c")"; out+="$(printf '%%%02X' $((v & 255)))" ;;
		esac
	done
	printf '%s\n' "$out"
}

# explorer.exe hands a URI to its registered protocol handler without a cmd.exe
# parse in between: `cmd.exe /c start` would try to expand every %XX% of a
# percent-encoded path as an environment variable. explorer.exe exits 1 even
# when it succeeded, so its status carries no meaning and is not returned.
win_open_uri() {
	local exe
	exe="$(win_exe explorer)" || return 1
	(cd /mnt/c 2>/dev/null || cd /; "$exe" "$1" >/dev/null 2>&1) || true
	return 0
}

# Compare two Windows paths the way Windows does: case-insensitive, no trailing
# backslash, and the WSL share name ignored. One machine can show the same
# distro as \\wsl$\<distro> (older WSL) and under its newer share name,
# depending on how the folder was opened.
_win_path_key() {
	local p="$1"
	case "$p" in '\\wsl'*'\'*) p="${p#\\\\wsl*\\}" ;; esac
	p="${p%\\}"
	printf '%s\n' "$p" | tr '[:upper:]' '[:lower:]'
}

# Open a WSL directory as an Obsidian vault in the Windows app.
#   0  a vault Obsidian already knows: opened through obsidian://open?path=
#   3  not registered yet: Obsidian's vault manager is opened instead, because
#      open?path= only reaches vaults Obsidian already knows (Obsidian URI docs);
#      the caller tells the user to pick "Open folder as vault"
#   1  no Windows side, or the path has no Windows form
# The registered path string is used as is: Obsidian matches it as a string, so
# handing it the other share spelling would not find the vault.
win_obsidian_open() {
	local dir="$1" want reg key p hit=""
	win_available || return 1
	want="$(win_to_windows "$dir")" || return 1
	[ -n "$want" ] || return 1
	key="$(_win_path_key "$want")"
	reg="$(win_appdata)/obsidian/obsidian.json"
	if [ -f "$reg" ]; then
		while IFS= read -r p; do
			[ -n "$p" ] || continue
			if [ "$(_win_path_key "$p")" = "$key" ]; then hit="$p"; break; fi
		done <<EOF
$(grep -oE '"path"[[:space:]]*:[[:space:]]*"[^"]*"' "$reg" | sed -E 's/^"path"[[:space:]]*:[[:space:]]*"//; s/"$//; s/\\\\/\\/g')
EOF
	fi
	if [ -n "$hit" ]; then
		win_open_uri "obsidian://open?path=$(win_uri_encode "$hit")" || return 1
		return 0
	fi
	win_open_uri "obsidian://choose-vault" || return 1
	return 3
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	case "${1:-}" in
		home) win_home ;;
		appdata) win_appdata ;;
		localappdata) win_localappdata ;;
		programfiles) win_programfiles ;;
		to-windows) win_to_windows "${2:?path}" ;;
		*) echo "usage: windows.sh home|appdata|localappdata|programfiles|to-windows <path>" >&2; exit 2 ;;
	esac
fi

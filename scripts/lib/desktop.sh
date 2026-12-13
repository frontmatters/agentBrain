#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# desktop.sh: the desktop side effects every add-on needs, one implementation per
# OS. Sourceable, no side effects on source. Pairs with platform.sh, which only
# detects; this file acts.
#
#   notify <title> <message>   desktop notification; never fails the caller
#   open_target <url|path>     open in the default app; exit 1 when nothing can
#
# Before this file each caller carried its own osascript line or xdg-open branch,
# so a notification only ever reached a Mac and WSL fell back to an xdg-open that
# a WSL distro rarely has (platform.sh named wslview, nothing called it).

_DESKTOP_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./platform.sh
command -v platform_os >/dev/null 2>&1 || . "$_DESKTOP_LIB_DIR/platform.sh"

# notify <title> <message>
#   macOS   osascript, title and message passed as arguments (never spliced into
#           the AppleScript source, where a quote in the message breaks it)
#   WSL     a Windows toast through powershell.exe (-EncodedCommand, so no quoting
#           crosses the Windows command line); notify-send is skipped there: a WSL
#           distro has no notification daemon for it to reach
#   Linux   notify-send (libnotify) when present
#   else    one plain line on stderr, so a log still carries the message
# Always returns 0: a missed notification must not fail the job that sent it.
notify() {
	local title="${1:-agentBrain}" msg="${2:-}"
	case "$(platform_os)" in
		darwin)
			command -v osascript >/dev/null 2>&1 && osascript \
				-e 'on run argv' -e 'display notification (item 2 of argv) with title (item 1 of argv)' -e 'end run' \
				"$title" "$msg" >/dev/null 2>&1 && return 0 || : ;;
		linux)
			if [ "$(platform_flavor)" = wsl ]; then
				_notify_wsl "$title" "$msg" && return 0 || :
			elif command -v notify-send >/dev/null 2>&1; then
				notify-send "$title" "$msg" >/dev/null 2>&1 && return 0 || :
			fi ;;
	esac
	printf '%s: %s\n' "$title" "$msg" >&2
	return 0
}

# Windows toast from WSL. The PowerShell AppUserModelID is the one a stock
# Windows always has registered; an unregistered id shows nothing on Windows 10+.
_notify_wsl() {
	command -v powershell.exe >/dev/null 2>&1 || return 1
	command -v iconv >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1 || return 1
	local t m ps enc
	# PowerShell single-quoted strings: the only escape is a doubled quote.
	t="${1//\'/\'\'}"; m="${2//\'/\'\'}"
	ps="[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > \$null
\$x = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
\$n = \$x.GetElementsByTagName('text')
\$null = \$n.Item(0).AppendChild(\$x.CreateTextNode('$t'))
\$null = \$n.Item(1).AppendChild(\$x.CreateTextNode('$m'))
\$id = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\\WindowsPowerShell\\v1.0\\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier(\$id).Show([Windows.UI.Notifications.ToastNotification]::new(\$x))"
	# -EncodedCommand takes base64 of UTF-16LE.
	enc="$(printf '%s' "$ps" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')" || return 1
	[ -n "$enc" ] || return 1
	powershell.exe -NoProfile -NonInteractive -EncodedCommand "$enc" >/dev/null 2>&1
}

# open_target <url|path>
#   macOS   open
#   WSL     wslview (wslu) when present, else explorer.exe, else cmd.exe /c start;
#           a file goes as its Windows path (wslpath -w), a URL as is
#   Linux   xdg-open
# Exit 1 when no opener exists here, so the caller can print the target instead.
open_target() {
	local target="$1"
	case "$(platform_os)" in
		darwin) command -v open >/dev/null 2>&1 && { open "$target"; return; } || : ;;
		linux)
			if [ "$(platform_flavor)" = wsl ]; then
				_open_wsl "$target"; return
			fi
			command -v xdg-open >/dev/null 2>&1 && { xdg-open "$target"; return; } || : ;;
	esac
	return 1
}

_open_wsl() {
	local target="$1" win
	if command -v wslview >/dev/null 2>&1; then wslview "$target"; return; fi
	win="$target"
	if [ -e "$target" ] && command -v wslpath >/dev/null 2>&1; then
		win="$(wslpath -w "$target" 2>/dev/null)" || win="$target"
	fi
	if command -v explorer.exe >/dev/null 2>&1; then
		# explorer.exe exits 1 even when it opened the target; its status says nothing.
		explorer.exe "$win" || true
		return 0
	fi
	if command -v cmd.exe >/dev/null 2>&1; then
		# The empty argument is start's window title; without it a quoted target
		# would be taken as the title and nothing would open.
		cmd.exe /c start "" "$win"
		return
	fi
	return 1
}

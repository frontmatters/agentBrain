#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# systemd-user.sh: the Linux/WSL half of agentBrain's background jobs. Sourceable,
# no side effects on source.
#
# On macOS each background job is a LaunchAgent; on Linux and WSL the same job is a
# systemd --user unit, written by these functions so every caller (scheduled add-ons,
# the daily loop, the guards' watch) gets the same files, the same names and the same
# message when systemd is not there. Unit names mirror the launchd labels:
#   local.agentbrain.<id>  -> agentbrain-addon-<id>.{service,timer}
#   dev.agentbrain.<name>  -> agentbrain-<name>.{service,timer}
#
# WSL runs systemd only when /etc/wsl.conf says [boot] systemd=true, so every caller
# asks sdu_available first and prints its explanation instead of a raw systemctl error.

_SDU_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/platform.sh
. "$_SDU_LIB_DIR/platform.sh"

# Where user units live. AGENTBRAIN_HOME, like setup-abh-autostart.sh, so a sandboxed
# install writes into its own home.
sdu_unit_dir() { printf '%s\n' "${AGENTBRAIN_HOME:-$HOME}/.config/systemd/user"; }

# sdu_unavailable_message [what]: why systemd --user cannot be used here and how to fix it.
sdu_unavailable_message() {
	local what="${1:-this job}"
	echo "systemd --user is not available, so ${what} cannot be set up."
	if [ "$(platform_flavor)" = wsl ]; then
		echo "WSL: enable systemd in /etc/wsl.conf ([boot] systemd=true), run 'wsl --shutdown' from Windows, reopen and run this again."
	elif ! command -v systemctl >/dev/null 2>&1; then
		echo "This system does not run systemd: run it by hand or from your own scheduler (cron)."
	else
		echo "No user session manager is reachable (an SSH or sudo shell?): run this from a login session, or 'loginctl enable-linger $(id -un)' once."
	fi
}

# _sdu_systemd_ok: systemctl --user works here (quiet).
_sdu_systemd_ok() { command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; }

# sdu_available [what]: 0 when systemctl --user works; otherwise the message on stderr, 1.
sdu_available() {
	_sdu_systemd_ok && return 0
	sdu_unavailable_message "${1:-}" >&2
	return 1
}

# ── Windows Task Scheduler fallback (WSL without systemd) ───────────────────────
# WSL runs systemd only with [boot] systemd=true. Without it a job becomes a Windows
# scheduled task under \agentBrain\ that starts this distro and runs
# a launcher script: schtasks /TR is capped at 261 characters, so the command, its
# PATH and its logs live in the script, not in the task.
_sdu_task_possible() { [ "$(platform_flavor)" = wsl ] && command -v schtasks.exe >/dev/null 2>&1; }

# sdu_scheduler_available: a job can be scheduled here, by systemd --user or by the
# Windows Task Scheduler. Quiet; asks, never installs.
sdu_scheduler_available() { _sdu_systemd_ok || _sdu_task_possible; }
_sdu_task_dir() { printf '%s\n' "${AGENTBRAIN_HOME:-$HOME}/.local/share/agentbrain/tasks"; }

# sdu_oncalendar_to_schtasks <oncalendar>: the schtasks schedule arguments for the
# OnCalendar forms sdu_cron_to_oncalendar produces; anything else is refused loudly.
sdu_oncalendar_to_schtasks() {
	local cal="$1" dow="" date time
	if [[ "$cal" =~ ^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\ (.*)$ ]]; then
		dow="$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:lower:]' '[:upper:]')"; cal="${BASH_REMATCH[2]}"
	fi
	date="${cal%% *}"; time="${cal#* }"
	if [[ "$date" == "*-*-*" ]]; then
		if [[ "$time" =~ ^\*:([0-9]{2}):00$ ]]; then
			if [ -z "$dow" ]; then echo "/SC HOURLY /MO 1 /ST 00:${BASH_REMATCH[1]}"; return 0; fi
		elif [[ "$time" =~ ^00/([0-9]+):([0-9]{2}):00$ ]]; then
			if [ -z "$dow" ]; then echo "/SC HOURLY /MO ${BASH_REMATCH[1]} /ST 00:${BASH_REMATCH[2]}"; return 0; fi
		elif [[ "$time" =~ ^\*:00/([0-9]+):00$ ]]; then
			if [ -z "$dow" ]; then echo "/SC MINUTE /MO ${BASH_REMATCH[1]}"; return 0; fi
		elif [[ "$time" =~ ^([0-9]{2}):([0-9]{2}):00$ ]]; then
			if [ -n "$dow" ]; then echo "/SC WEEKLY /D $dow /ST ${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"; else echo "/SC DAILY /ST ${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"; fi
			return 0
		fi
	elif [[ "$date" =~ ^\*-\*-([0-9]{2})$ ]] && [ -z "$dow" ] && [[ "$time" =~ ^([0-9]{2}):([0-9]{2}):00$ ]]; then
		echo "/SC MONTHLY /D ${date##*-} /ST ${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"; return 0
	fi
	echo "OnCalendar '$1': no Windows Task Scheduler equivalent" >&2
	return 1
}

# _sdu_task_install <name> <description> <loop:0|1> <out-log> <err-log> <schedule args> <cmd...>
_sdu_task_install() {
	local name="$1" desc="$2" loop="$3" out="$4" err="$5" sched="$6"; shift 6
	local dir launcher cmd="" a; dir="$(_sdu_task_dir)"; launcher="$dir/$name.sh"
	mkdir -p "$dir" "$(dirname "$out")" "$(dirname "$err")"
	for a in "$@"; do cmd+="'${a//\'/\'\\\'\'}' "; done
	cmd="${cmd% } >>'$out' 2>>'$err'"
	{
		printf '#!/bin/sh\n# agentBrain: %s (Windows Task Scheduler, WSL without systemd)\n' "$desc"
		printf "export PATH='%s' HOME='%s'\n" "$(sdu_job_path)" "${AGENTBRAIN_HOME:-$HOME}"
		printf "cd '%s' || exit 1\n" "${AGENTBRAIN_HOME:-$HOME}"
		if [ "$loop" = 1 ]; then printf 'while :; do %s; sleep 10; done\n' "$cmd"; else printf '%s\n' "$cmd"; fi
	} > "$launcher"
	chmod +x "$launcher"
	# shellcheck disable=SC2086 # the schedule is several schtasks arguments
	schtasks.exe /Create /F /TN "agentBrain\\$name" /TR "wsl.exe -d ${WSL_DISTRO_NAME:-Ubuntu} -- sh $launcher" $sched >/dev/null || {
		echo "schtasks could not create agentBrain\\$name" >&2; return 1; }
	echo "✓ $name scheduled in the Windows Task Scheduler (agentBrain\\$name), logs in $out"
	echo "  It runs while you are signed in to Windows; turning on systemd in WSL runs it as a systemd timer instead."
}

# sdu_quote <word>: one ExecStart word. systemd splits on spaces and expands % and $.
sdu_quote() {
	local a="$1"
	a="${a//\\/\\\\}"; a="${a//\"/\\\"}"; a="${a//%/%%}"; a="${a//\$/\$\$}"
	printf '"%s"' "$a"
}

# _sdu_field <value> <min> <max> <start-for-*/N> <name>: one cron field as OnCalendar.
_sdu_field() {
	local v="$1" lo="$2" hi="$3" start="$4" name="$5" n
	if [ "$v" = "*" ]; then echo "*"; return 0; fi
	if [[ "$v" =~ ^\*/([0-9]+)$ ]]; then
		n=$((10#${BASH_REMATCH[1]}))
		if [ "$n" -lt 1 ] || [ "$n" -gt "$hi" ]; then echo "cron ${name} '${v}': step out of range" >&2; return 1; fi
		echo "${start}/${n}"; return 0
	fi
	if [[ "$v" =~ ^[0-9]+$ ]]; then
		n=$((10#$v))
		if [ "$n" -lt "$lo" ] || [ "$n" -gt "$hi" ]; then echo "cron ${name} '${v}': out of range ${lo}-${hi}" >&2; return 1; fi
		printf '%02d\n' "$n"; return 0
	fi
	echo "cron ${name} '${v}': only a number, '*' or '*/N' is supported (no lists, ranges or names)" >&2
	return 1
}

# sdu_cron_to_oncalendar "<min> <hour> <dom> <month> <dow>": the OnCalendar expression.
# Covers the forms add-on manifests use (number, '*', '*/N'); everything else is refused
# loudly rather than translated into a schedule that runs at the wrong time.
sdu_cron_to_oncalendar() {
	local cron="$1" min hour dom mon dow extra
	case "$cron" in @*) echo "cron '${cron}': @-shortcuts are not supported, write the five fields" >&2; return 1 ;; esac
	read -r min hour dom mon dow extra <<<"$cron"
	if [ -z "$dow" ] || [ -n "$extra" ]; then echo "cron '${cron}': must be exactly 5 fields" >&2; return 1; fi
	# cron ORs a day-of-month and a weekday that are both set; OnCalendar ANDs them.
	if [ "$dom" != "*" ] && [ "$dow" != "*" ]; then
		echo "cron '${cron}': day-of-month and weekday both set (cron ORs them, systemd would AND them)" >&2; return 1
	fi
	local m h d mo w=""
	m="$(_sdu_field "$min" 0 59 00 minute)" || return 1
	h="$(_sdu_field "$hour" 0 23 00 hour)" || return 1
	d="$(_sdu_field "$dom" 1 31 01 day-of-month)" || return 1
	mo="$(_sdu_field "$mon" 1 12 01 month)" || return 1
	if [ "$dow" != "*" ]; then
		if ! [[ "$dow" =~ ^[0-7]$ ]]; then
			echo "cron weekday '${dow}': only a single number 0-7 or '*' is supported" >&2; return 1
		fi
		local names=(Sun Mon Tue Wed Thu Fri Sat Sun)
		w="${names[$dow]} "
	fi
	printf '%s*-%s-%s %s:%s:00\n' "$w" "$mo" "$d" "$h" "$m"
}

# PATH for a job: user-scoped tools first (uv, pipx, bun, linuxbrew), then the system.
# On WSL the Windows system dirs from the enabling shell's PATH go last: without
# them a job cannot reach powershell.exe, cmd.exe or explorer.exe, and notify and
# open from a timer fall back to stderr. Only dirs under Windows' own folder are
# taken, never user program dirs, and Linux tools keep precedence.
sdu_job_path() {
	local h="${AGENTBRAIN_HOME:-$HOME}" p="/usr/local/bin:/usr/bin:/bin" d
	[ -d /home/linuxbrew/.linuxbrew/bin ] && p="/home/linuxbrew/.linuxbrew/bin:$p"
	[ -d "$h/.bun/bin" ] && p="$h/.bun/bin:$p"
	[ -d "$h/.local/bin" ] && p="$h/.local/bin:$p"
	if [ "$(platform_flavor)" = wsl ]; then
		local IFS=:
		for d in $PATH; do
			case "$(printf '%s' "$d" | tr '[:upper:]' '[:lower:]')" in
				/mnt/?/windows/system32|/mnt/?/windows/system32/*|/mnt/?/windows) p="$p:$d" ;;
			esac
		done
	fi
	printf '%s\n' "$p"
}

# _sdu_execstart <cmd> [args...]: the ExecStart value, every word quoted.
_sdu_execstart() { local out="" a; for a in "$@"; do out+="$(sdu_quote "$a") "; done; printf '%s\n' "${out% }"; }

# _sdu_write_service <name> <description> <type> <restart|-> <out-log> <err-log> <install-line> <cmd...>
_sdu_write_service() {
	local name="$1" desc="$2" type="$3" restart="$4" out="$5" err="$6" install="$7"; shift 7
	local dir; dir="$(sdu_unit_dir)"
	mkdir -p "$dir" "$(dirname "$out")" "$(dirname "$err")"
	{
		printf '[Unit]\nDescription=%s\n\n[Service]\nType=%s\n' "$desc" "$type"
		printf 'ExecStart=%s\n' "$(_sdu_execstart "$@")"
		printf 'WorkingDirectory=%s\n' "${AGENTBRAIN_HOME:-$HOME}"
		printf 'Environment="PATH=%s" "HOME=%s"\n' "$(sdu_job_path)" "${AGENTBRAIN_HOME:-$HOME}"
		if [ "$restart" != - ]; then printf 'Restart=%s\nRestartSec=10\n' "$restart"; fi
		printf 'StandardOutput=append:%s\nStandardError=append:%s\n' "$out" "$err"
		if [ -n "$install" ]; then printf '\n[Install]\n%s\n' "$install"; fi
	} > "$dir/$name.service"
}

# sdu_install_timer <name> <description> <oncalendar> <out-log> <err-log> <cmd> [args...]
# A oneshot service plus a timer. Persistent=true runs a time missed while the machine
# was off at the next boot, as launchd's StartCalendarInterval does after sleep.
sdu_install_timer() {
	local name="$1" desc="$2" cal="$3" out="$4" err="$5"; shift 5
	if ! _sdu_systemd_ok && _sdu_task_possible; then
		local sched; sched="$(sdu_oncalendar_to_schtasks "$cal")" || return 1
		_sdu_task_install "$name" "$desc" 0 "$out" "$err" "$sched" "$@"
		return
	fi
	sdu_available "$desc" || return 1
	_sdu_write_service "$name" "$desc" oneshot - "$out" "$err" "" "$@"
	printf '[Unit]\nDescription=%s (timer)\n\n[Timer]\nOnCalendar=%s\nPersistent=true\n\n[Install]\nWantedBy=timers.target\n' \
		"$desc" "$cal" > "$(sdu_unit_dir)/$name.timer"
	systemctl --user daemon-reload
	systemctl --user enable --now "$name.timer"
	echo "✓ ${name}.timer enabled (OnCalendar=${cal}), logs in ${out}"
}

# sdu_install_service <name> <description> <out-log> <err-log> <cmd> [args...]
# A long-running service from login, restarted when it stops: launchd's RunAtLoad+KeepAlive.
sdu_install_service() {
	local name="$1" desc="$2" out="$3" err="$4"; shift 4
	if ! _sdu_systemd_ok && _sdu_task_possible; then
		_sdu_task_install "$name" "$desc" 1 "$out" "$err" "/SC ONLOGON" "$@"
		return
	fi
	sdu_available "$desc" || return 1
	_sdu_write_service "$name" "$desc" simple always "$out" "$err" "WantedBy=default.target" "$@"
	systemctl --user daemon-reload
	systemctl --user enable --now "$name.service"
	echo "✓ ${name}.service enabled (starts at login), logs in ${out}"
}

# sdu_remove <name>: disable, stop and delete <name>.timer and <name>.service. Idempotent.
# Without a reachable user manager the files still go, so nothing starts at next login.
sdu_remove() {
	local name="$1" dir u removed=0; dir="$(sdu_unit_dir)"
	if command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1; then
		for u in "$name.timer" "$name.service"; do
			if [ -f "$dir/$u" ]; then systemctl --user disable --now "$u" >/dev/null 2>&1 || true; fi
		done
	fi
	for u in "$name.timer" "$name.service"; do
		if [ -f "$dir/$u" ]; then rm -f "$dir/$u"; removed=1; echo "✓ removed $dir/$u"; fi
	done
	if [ "$removed" = 1 ] && command -v systemctl >/dev/null 2>&1; then
		systemctl --user daemon-reload >/dev/null 2>&1 || true
	fi
	local launcher; launcher="$(_sdu_task_dir)/$name.sh"
	if [ -f "$launcher" ]; then
		if command -v schtasks.exe >/dev/null 2>&1; then schtasks.exe /Delete /F /TN "agentBrain\\$name" >/dev/null 2>&1 || true; fi
		rm -f "$launcher"; echo "✓ removed the scheduled task agentBrain\\$name"
	fi
	return 0
}

# sdu_task_installed <name>: it was scheduled in the Windows Task Scheduler.
sdu_task_installed() { [ -f "$(_sdu_task_dir)/$1.sh" ]; }

# sdu_run_now <name>: run a scheduled job once, wherever it was scheduled.
sdu_run_now() {
	if sdu_task_installed "$1"; then
		schtasks.exe /Run /TN "agentBrain\\$1" >/dev/null || return 1
		echo "✓ started agentBrain\\$1 once (Windows Task Scheduler)"
		return 0
	fi
	systemctl --user start "$1.service" || return 1
	echo "✓ started $1.service once"
}

# sdu_is_installed <name>: a unit file for it exists.
sdu_is_installed() { [ -f "$(sdu_unit_dir)/$1.timer" ] || [ -f "$(sdu_unit_dir)/$1.service" ] || [ -f "$(_sdu_task_dir)/$1.sh" ]; }

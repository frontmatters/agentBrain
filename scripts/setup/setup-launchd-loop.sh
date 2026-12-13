#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# setup-launchd-loop.sh — install/uninstall the agentBrain self-improving-loop
# job (its autonomous trigger): a launchd agent on macOS, a systemd --user
# timer on Linux/WSL. Safe to re-run (idempotent — unloads existing before
# re-loading).
#
# Usage:
#   bash scripts/setup/setup-launchd-loop.sh                # install + bootstrap
#   bash scripts/setup/setup-launchd-loop.sh --uninstall    # remove
#   bash scripts/setup/setup-launchd-loop.sh --kickstart    # install + fire once now
#   bash scripts/setup/setup-launchd-loop.sh --status       # exit 0 installed, 1 not,
#                                                           # 3 no usable scheduler here
#
# Other platforms: exit 2 (not applicable).

set -euo pipefail

VAULT="${VAULT:-$(cd "$(dirname "$0")/../.." && pwd)}"
AGENT_HOME="${AGENTBRAIN_HOME:-$HOME}"
LABEL="dev.agentbrain.loop"
UNIT_NAME="agentbrain-loop"
PLIST_TEMPLATE="${VAULT}/system/launchd/${LABEL}.plist.template"
PLIST_PATH="${AGENT_HOME}/Library/LaunchAgents/${LABEL}.plist"
LOGS_DIR="${VAULT}/vault/logs"  # in-brain logs (per connector model — brain content lives in brain)

UNINSTALL=false
KICKSTART=false
STATUS=false
for arg in "$@"; do
	case "$arg" in
		--uninstall) UNINSTALL=true ;;
		--kickstart) KICKSTART=true ;;
		--status) STATUS=true ;;
		*) echo "Unknown arg: $arg" >&2; exit 2 ;;
	esac
done

case "$(uname -s)" in
	Darwin) ;;
	Linux)
		# Linux/WSL: the same job as a systemd --user timer. Daily at 04:00 like the plist;
		# Persistent=true does what the plist's RunAtLoad is there for: a run missed while
		# the machine was off happens at the next boot.
		# shellcheck source=scripts/lib/systemd-user.sh
		. "$(cd "$(dirname "$0")" && pwd)/../lib/systemd-user.sh"
		if [ "$STATUS" = true ]; then
			sdu_is_installed "$UNIT_NAME" && exit 0
			sdu_scheduler_available || exit 3
			exit 1
		fi
		if [ "$UNINSTALL" = true ]; then sdu_remove "$UNIT_NAME"; exit 0; fi
		sdu_install_timer "$UNIT_NAME" "agentBrain self-improving loop" '*-*-* 04:00:00' \
			"${LOGS_DIR}/loop-tick.out.log" "${LOGS_DIR}/loop-tick.err.log" \
			/bin/bash "${VAULT}/scripts/flow/loop-tick.sh" || exit 1
		if [ "$KICKSTART" = true ]; then
			systemctl --user start "${UNIT_NAME}.service"
			echo "✓ Kickstarted once — check ${LOGS_DIR}/loop-tick.out.log for output"
		fi
		exit 0 ;;
	*)
		echo "setup-launchd-loop: no scheduler for $(uname -s) — skip"
		exit 2 ;;
esac

UID_NUMERIC="$(id -u)"
TARGET_DOMAIN="gui/${UID_NUMERIC}"

if [ "$STATUS" = true ]; then
	[ -f "$PLIST_PATH" ] && exit 0
	exit 1
fi

if [ "$UNINSTALL" = true ]; then
	if launchctl print "${TARGET_DOMAIN}/${LABEL}" >/dev/null 2>&1; then
		launchctl bootout "${TARGET_DOMAIN}/${LABEL}" 2>/dev/null || true
		echo "✓ Unloaded ${LABEL}"
	fi
	if [ -f "$PLIST_PATH" ]; then
		rm "$PLIST_PATH"
		echo "✓ Removed ${PLIST_PATH}"
	fi
	exit 0
fi

if [ ! -f "$PLIST_TEMPLATE" ]; then
	echo "setup-launchd-loop: template missing: $PLIST_TEMPLATE" >&2
	exit 1
fi

mkdir -p "$(dirname "$PLIST_PATH")" "$LOGS_DIR"

# Render template — substitute {{VAULT}} and {{HOME}} with actual paths.
sed -e "s|{{VAULT}}|${VAULT}|g" -e "s|{{HOME}}|${AGENT_HOME}|g" "$PLIST_TEMPLATE" > "$PLIST_PATH"

# Validate before loading — plutil -lint reports XML/plist errors with line numbers.
if ! plutil -lint "$PLIST_PATH" >/dev/null; then
	echo "setup-launchd-loop: rendered plist failed plutil -lint:" >&2
	plutil -lint "$PLIST_PATH" >&2
	exit 1
fi

# Idempotent reload: bootout if already loaded, then bootstrap.
if launchctl print "${TARGET_DOMAIN}/${LABEL}" >/dev/null 2>&1; then
	launchctl bootout "${TARGET_DOMAIN}/${LABEL}" 2>/dev/null || true
fi
launchctl bootstrap "$TARGET_DOMAIN" "$PLIST_PATH"
echo "✓ Loaded ${LABEL} → daily at 04:00, logs in ${LOGS_DIR}/loop-tick.{out,err}.log"

if [ "$KICKSTART" = true ]; then
	launchctl kickstart -k "${TARGET_DOMAIN}/${LABEL}"
	echo "✓ Kickstarted once — check ${LOGS_DIR}/loop-tick.out.log for output"
fi

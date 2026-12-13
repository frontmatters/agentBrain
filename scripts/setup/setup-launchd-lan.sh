#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# setup-launchd-lan.sh — install/uninstall the two LAN jobs of a host that serves
# agentBrain on the LAN: the git daemon that exports the checkout and the
# lan-install job. launchd agents on macOS (templates in system/launchd/; rendering
# them here keeps their paths in step with the checkout, a hand-rendered copy keeps
# old paths), systemd --user services on Linux/WSL. Safe to re-run (idempotent:
# unloads before re-loading).
#
# Usage:
#   bash scripts/setup/setup-launchd-lan.sh                # install + start both
#   bash scripts/setup/setup-launchd-lan.sh --uninstall    # stop + remove both
#
# Other platforms: exit 2 (not applicable).
set -euo pipefail

VAULT="${VAULT:-$(cd "$(dirname "$0")/../.." && pwd)}"
AGENT_HOME="${AGENTBRAIN_HOME:-$HOME}"
LABELS="dev.agentbrain.git-daemon dev.agentbrain.lan-install"
LOGS_DIR="${VAULT}/vault/logs"

UNINSTALL=false
for arg in "$@"; do
	case "$arg" in
		--uninstall) UNINSTALL=true ;;
		*) echo "Unknown arg: $arg" >&2; exit 2 ;;
	esac
done

case "$(uname -s)" in
	Darwin) ;;
	Linux)
		# The same two jobs as systemd --user services: Restart=always and
		# WantedBy=default.target are the plists' KeepAlive and RunAtLoad. git is found
		# through the service's PATH; only repos with git-daemon-export-ok are exported.
		# shellcheck source=scripts/lib/systemd-user.sh
		. "$(cd "$(dirname "$0")" && pwd)/../lib/systemd-user.sh"
		if [ "$UNINSTALL" = true ]; then
			sdu_remove agentbrain-git-daemon
			sdu_remove agentbrain-lan-install
			exit 0
		fi
		sdu_available "the LAN git daemon and installer" || exit 1
		sdu_install_service agentbrain-git-daemon "agentBrain LAN git daemon" \
			"${LOGS_DIR}/git-daemon.out.log" "${LOGS_DIR}/git-daemon.err.log" \
			/usr/bin/env git daemon "--base-path=${AGENT_HOME}/Developer" --reuseaddr --informative-errors
		sdu_install_service agentbrain-lan-install "agentBrain LAN install channel" \
			"${LOGS_DIR}/lan-install.out.log" "${LOGS_DIR}/lan-install.err.log" \
			/bin/bash "${VAULT}/scripts/installer/serve-lan.sh" --daemon
		# WSL2 sits behind a NAT: the services listen inside the distro only. Reaching
		# them from the LAN needs Windows-side changes (admin), which stay the owner's
		# call, so they are named, not made.
		if [ "$(platform_flavor)" = wsl ]; then
			echo "Note: WSL2 is NATed, so LAN clients cannot reach these services without mirrored networking (networkingMode=mirrored in .wslconfig) or a netsh portproxy; neither is set up here."
		fi
		exit 0 ;;
	*)
		echo "setup-launchd-lan: no service manager for $(uname -s) — skip"
		exit 2 ;;
esac

TARGET_DOMAIN="gui/$(id -u)"

for LABEL in $LABELS; do
	PLIST_TEMPLATE="${VAULT}/system/launchd/${LABEL}.plist.template"
	PLIST_PATH="${AGENT_HOME}/Library/LaunchAgents/${LABEL}.plist"

	if launchctl print "${TARGET_DOMAIN}/${LABEL}" >/dev/null 2>&1; then
		launchctl bootout "${TARGET_DOMAIN}/${LABEL}" 2>/dev/null || true
		[ "$UNINSTALL" = true ] && echo "✓ Unloaded ${LABEL}"
	fi
	if [ "$UNINSTALL" = true ]; then
		if [ -f "$PLIST_PATH" ]; then
			rm "$PLIST_PATH"
			echo "✓ Removed ${PLIST_PATH}"
		fi
		continue
	fi

	if [ ! -f "$PLIST_TEMPLATE" ]; then
		echo "setup-launchd-lan: template missing: $PLIST_TEMPLATE" >&2
		exit 1
	fi
	mkdir -p "$(dirname "$PLIST_PATH")" "$LOGS_DIR"
	# Render: {{VAULT}} is the checkout, {{HOME}} the agent home.
	sed -e "s|{{VAULT}}|${VAULT}|g" -e "s|{{HOME}}|${AGENT_HOME}|g" "$PLIST_TEMPLATE" > "$PLIST_PATH"
	launchctl bootstrap "$TARGET_DOMAIN" "$PLIST_PATH"
	echo "✓ Loaded ${LABEL}, logs in ${LOGS_DIR}"
done

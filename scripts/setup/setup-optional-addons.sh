#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# setup-optional-addons.sh — offer the registry add-ons a fresh install does not
# carry, none ticked, and install the ones picked.
#
# An add-on brings its own prerequisites: installing one runs the privacy
# question and then offers every runtime its manifest declares
# (runtime_requires), so yt-dlp arrives with youtube-digest and ollama with the
# add-ons that need it, and nothing arrives for an add-on nobody picked. That is
# why the core install no longer asks about those tools itself.
#
# Unlike the default add-ons step this never answers for the user: these may
# send content out or install software, so each question stays with the person
# at the terminal. Without a terminal the step only says where to find them.
#
# The agent dashboard gets a question of its own before the list (and is left
# out of the list): a live view of the agent sessions is worth naming, and it
# brings tmux on Linux/WSL and an optional login service.
set -uo pipefail
ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
cd "$ROOT_DIR" || exit 1
STATE="${ADDONS_STATE:-vault/addons}"
DASHBOARD=agent-dashboard

have_tty() { [ -t 0 ] || { [ -e /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; }; }
later() { echo "  Later: brain addons (browse, then brain addons install <id>)"; }

if ! have_tty || [ "${AGENTBRAIN_ASSUME_YES:-0}" = "1" ]; then
	echo "Optional add-ons are not installed without you choosing them."
	later; exit 0
fi

# shellcheck source=../installer/prompt-helper.sh
. "$ROOT_DIR/scripts/installer/prompt-helper.sh" 2>/dev/null || { later; exit 0; }
# shellcheck source=../lib/platform.sh
. "$ROOT_DIR/scripts/lib/platform.sh"
# shellcheck source=../lib/capability-install.sh
. "$ROOT_DIR/scripts/lib/capability-install.sh"

# offer_dashboard: one question (default no), skipped when it is already on.
# On yes: install it, offer tmux where the console needs it, then ask about
# the login service (default no).
offer_dashboard() {
	[ -f "$STATE/$DASHBOARD/enabled" ] && return 0
	echo ""
	echo "Agent dashboard: a live, local view of your agent sessions (brain dashboard;"
	echo "  brain dashboard layout <folder> opens a tmux layout for a project)."
	if ! ab_prompt_confirm --default no "Install the agent dashboard?"; then
		echo "  Skipped. Later: brain addons install $DASHBOARD"
		return 0
	fi
	if ! bash scripts/addons.sh install "$DASHBOARD" </dev/tty; then
		echo "  $DASHBOARD not installed (try later: brain addons install $DASHBOARD)" >&2
		return 1
	fi
	echo "  installed $DASHBOARD"
	if [ "$(platform_os)" = linux ] && ! platform_has tmux; then
		echo "  Its console and project layouts use tmux."
		offer_install tmux || true
	fi
	if ab_prompt_confirm --default no "Start the agent dashboard automatically at login?"; then
		bash scripts/brain.sh dashboard autostart enable || echo "  Autostart had issues. Later: brain dashboard autostart enable" >&2
	else
		echo "  Later: brain dashboard autostart enable"
	fi
	return 0
}
# The dashboard is bundled in a source checkout and comes from the registry in
# a release; either way it is asked about here and left out of the list.
offer_all="$(bash scripts/addons.sh offerable 2>/dev/null || true)"
dash_rc=0
if [ -d "system/addons/$DASHBOARD" ] || printf '%s\n' "$offer_all" | cut -f1 | grep -qx "$DASHBOARD"; then
	offer_dashboard || dash_rc=1
fi
offer="$(printf '%s\n' "$offer_all" | awk -F'\t' -v d="$DASHBOARD" 'NF && $1 != d')"
if [ -z "$offer" ]; then
	echo "No optional add-ons to offer (registry unreachable, or all present)."
	later; exit "$dash_rc"
fi

privacy_label() {
	case "$1" in
		sends-all)  echo "sends data to an outside service" ;;
		sends-docs) echo "sends selected notes to a model you choose" ;;
		local-only) echo "stays on this machine, never syncs" ;;
		*)          echo "stays on this machine" ;;
	esac
}

ids=(); labels=()
while IFS=$'\t' read -r id name privacy runtime; do
	[ -n "$id" ] || continue
	# offerable writes "-" for an empty field so the columns never shift.
	[ "$name" = "-" ] && name=""; [ "$privacy" = "-" ] && privacy=""; [ "$runtime" = "-" ] && runtime=""
	needs="${runtime:+; installs ${runtime// /, } when enabled}"
	ids+=("$id")
	labels+=("${name:-$id} ($(privacy_label "$privacy")${needs})")
done <<<"$offer"

echo ""
echo "Optional add-ons. None ticked; each one you pick asks its own questions."
if ! ab_prompt_multi --default "" "Install any of these?" "${labels[@]}"; then
	later; exit "$dash_rc"
fi
chosen=()
for idx in $REPLY; do chosen+=("${ids[$idx]}"); done
[ "${#chosen[@]}" -gt 0 ] || { echo "  Nothing picked."; later; exit "$dash_rc"; }

failed=$dash_rc
for id in "${chosen[@]}"; do
	echo ""
	if bash scripts/addons.sh install "$id" </dev/tty; then
		echo "  installed $id"
	else
		echo "  $id not installed (try later: brain addons install $id)" >&2
		failed=1
	fi
done
exit "$failed"

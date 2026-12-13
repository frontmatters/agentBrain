#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# loop-tick.sh — one tick of the self-improving loop: capture findings from all
# registered detectors, then refresh the startup-context surface.
#
# This is what the launchd agent (dev.agentbrain.loop) invokes on schedule.
# Also runnable by hand for ad-hoc refresh.
#
# Add a detector here once it supports --json output (see capture-findings.sh
# for the wire-up requirement). A failing detector logs + continues; one broken
# checker should not silence the rest of the loop. A detector whose script is
# not in this checkout is skipped: a release ships only the checks a user's
# doctor runs, so some detectors below exist only in the source checkout.

set -uo pipefail   # not -e: we want to continue past individual detector failures
SCRIPT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"

DETECTORS=(
	"check-vault-content"
	"check-gitea-ratchet"
	"check-open-work"
	"check-security-advisories"
)

ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

echo "loop-tick: starting at $(ts)"

for det in "${DETECTORS[@]}"; do
	if [ ! -x "$SCRIPT_DIR/../$det.sh" ]; then
		echo "loop-tick: $det is not in this checkout; skipped"
		continue
	fi
	echo "loop-tick: capturing $det..."
	if ! bash "$SCRIPT_DIR/../capture-findings.sh" "$det"; then
		echo "loop-tick: detector $det failed; continuing with the rest" >&2
	fi
done

# Machine-specific checks: a job that stopped running cannot report itself, so the
# tick runs the commands listed in <vault>/config/loop-tick-hooks.txt, one per line
# (# starts a comment). A failing hook logs and the tick continues.
HOOKS="$(. "$SCRIPT_DIR/../lib/vault.sh" >/dev/null 2>&1 && printf '%s/config/loop-tick-hooks.txt' "$VAULT_DIR")"
if [ -f "$HOOKS" ]; then
	while IFS= read -r hook; do
		case "$hook" in ''|'#'*) continue ;; esac
		echo "loop-tick: hook $hook"
		bash -c "$hook" || echo "loop-tick: hook failed: $hook" >&2
	done < "$HOOKS"
fi

echo "loop-tick: rendering findings-triage backlog..."
bash "$SCRIPT_DIR/../reports/render-findings-backlog.sh" || echo "loop-tick: render-findings-backlog failed" >&2

echo "loop-tick: refreshing startup-context..."
bash "$SCRIPT_DIR/update-startup-context.sh" || echo "loop-tick: update-startup-context failed" >&2

echo "loop-tick: done at $(ts)"

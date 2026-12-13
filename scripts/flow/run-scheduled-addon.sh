#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# run-scheduled-addon.sh <addon-id> <bin> [args...] — what a scheduled addon's launchd job
# runs. Several machines share one vault, so a job installed on each would run on each:
# two outputs, two uploads, twice the model calls. The CMDB says where it belongs
# (`hosted_on` on vault/integrations/<addon-id>.md); on any other machine this exits 0
# without running. No note or no hosted_on: it runs, as before. A CMDB that cannot be
# read also runs: a missed run is worse than a second one. Then it waits for room
# (the vault's admission command) before it starts.
set -uo pipefail

ID="${1:?usage: run-scheduled-addon.sh <addon-id> <bin> [args...]}"
BIN="${2:?usage: run-scheduled-addon.sh <addon-id> <bin> [args...]}"
shift 2

ROOT="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
# Pull first (fast-forward only, bounded, quiet when current), so the job decides on the
# CMDB as it is now: moving hosted_on to another machine takes effect at its next run.
bash "$ROOT/scripts/sync/pull-vault.sh" || true
reason="$(AGENTBRAIN_DIR="$ROOT" bash "$ROOT/system/skills/brain-cmdb/bin/brain-cmdb" runs-here "$ID" 2>&1 >/dev/null)"
rc=$?
if [ "$rc" -eq 3 ]; then
	echo "$(date '+%F %T') skip: $reason"
	exit 0
fi
[ "$rc" -eq 0 ] || echo "$(date '+%F %T') run-scheduled-addon: CMDB check failed ($rc), running anyway: $reason" >&2
# Resources: wait while the machine's admission command refuses (checked every minute,
# up to RUN_SCHEDULED_WAIT seconds, default 30 minutes). launchd does not replay a
# missed run, so a weekly job that simply skipped would lose its week. Still refused:
# skip, loudly. The command is the vault's to name, not the framework's: the first line
# of vault/config/schedule-admit (AGENTBRAIN_SCHEDULE_ADMIT overrides), for example a
# memory guard's `admit`. None configured: no wait.
ADMIT="${AGENTBRAIN_SCHEDULE_ADMIT:-}"
if [ -z "$ADMIT" ]; then
	# shellcheck source=../lib/vault.sh
	. "$ROOT/scripts/lib/vault.sh"
	[ -f "${VAULT_DIR:-}/config/schedule-admit" ] && ADMIT="$(head -n1 "$VAULT_DIR/config/schedule-admit")"
fi
if [ -n "$ADMIT" ]; then
	wait="${RUN_SCHEDULED_WAIT:-1800}" waited=0
	until why="$(bash -c "$ADMIT" 2>&1)"; do
		if [ "$waited" -ge "$wait" ]; then
			echo "$(date '+%F %T') $ID not run: admission refused for ${waited}s ($why)" >&2
			exit 0
		fi
		sleep 60; waited=$((waited + 60))
	done
fi
exec "$BIN" "$@"

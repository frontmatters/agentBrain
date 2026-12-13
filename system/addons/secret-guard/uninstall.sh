#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The brain this addon belongs to: AGENTBRAIN_DIR when the addon runs from a copy
# (the isolated install test), else three levels up, like every bundled addon.
BRAIN_ROOT="${AGENTBRAIN_DIR:-$(cd "$HERE/../../.." && pwd)}"
# shellcheck source=scripts/lib/agent-dirs.sh
. "$BRAIN_ROOT/scripts/lib/agent-dirs.sh"
SETTINGS="$(claude_settings_file)"
[ -f "$SETTINGS" ] || exit 0
COMMAND="python3 \"$HERE/claude-pretooluse-secret-guard.py\"" SETTINGS="$SETTINGS" python3 - <<'PY'
import json, os, pathlib
p = pathlib.Path(os.environ['SETTINGS'])
data = json.loads(p.read_text())
hooks = data.get('hooks', {}).get('PreToolUse', [])
command = os.environ['COMMAND']
for entry in list(hooks):
    own = [h for h in entry.get('hooks', []) if h.get('command') == command]
    if not own:
        continue
    entry['hooks'] = [h for h in entry['hooks'] if h.get('command') != command]
    if not entry['hooks']:
        hooks.remove(entry)
    p.write_text(json.dumps(data, indent=2) + '\n')
PY
printf 'secret-guard: own Claude hook removed; Pi extension must be unlinked separately.\n'

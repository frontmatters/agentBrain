#!/usr/bin/env bash
set -euo pipefail
FACTORY="${FACTORY_PATH:-$PWD}"
[ "${1:-}" = --confirm ] || { echo 'factory-rollback: destructive; rerun with --confirm' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Lanes come from the shared profile normalizer, so a composite factory
# (lanes under `framework`) rolls back the same way as a standard one.
LIVE="$(python3 "$ROOT/factory-profile.py" "$FACTORY" | python3 -c 'import json,sys; print(json.load(sys.stdin)["lanes"]["live"] or "")')"
[ -n "$LIVE" ] || { echo 'factory-rollback: no live lane configured' >&2; exit 2; }
REF_FILE="$FACTORY/R&D/logs/factory-previous-live-ref"
[ -s "$REF_FILE" ] || { echo 'factory-rollback: no recorded previous live ref' >&2; exit 2; }
REF=$(tr -d '[:space:]' < "$REF_FILE")
git -C "$LIVE" reset --hard "$REF"
echo "factory-rollback: live reset to $(git -C "$LIVE" rev-parse --short HEAD)"

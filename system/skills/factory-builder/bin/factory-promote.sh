#!/usr/bin/env bash
set -euo pipefail
FACTORY="${FACTORY_PATH:-$PWD}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The gate must not block on the live lane being behind or incomplete: that is what this promotion fixes.
FACTORY_PROMOTE=1 "$ROOT/factory-check.sh"
# bash 3.2 (macOS default) has no mapfile/readarray: same result via read.
V=()
# Lanes come from the shared profile normalizer, so a composite factory
# (lanes under `framework`) promotes the same way as a standard one.
while IFS= read -r _fb_line; do V+=("$_fb_line"); done < <(python3 "$ROOT/factory-profile.py" "$FACTORY" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["lanes"]["next"] or ""); print(d["lanes"]["live"] or "")')
NEXT="${V[0]:-}"; LIVE="${V[1]:-}"
[ -n "$NEXT" ] || { echo 'factory-promote: no next lane configured' >&2; exit 2; }
[ -n "$LIVE" ] || { echo 'factory-promote: no live lane configured' >&2; exit 2; }
NEXT_BRANCH=$(git -C "$NEXT" branch --show-current)
[ -n "$NEXT_BRANCH" ] || { echo 'factory-promote: next is detached' >&2; exit 2; }
[ "$(git -C "$NEXT" rev-parse --git-common-dir)" = "$(git -C "$LIVE" rev-parse --git-common-dir)" ] || { echo 'factory-promote: lanes do not share a git repository' >&2; exit 2; }
bash "$ROOT/factory-lane-origin.sh" "$FACTORY"
PREVIOUS=$(git -C "$LIVE" rev-parse HEAD)
mkdir -p "$FACTORY/R&D/logs"
printf '%s\n' "$PREVIOUS" > "$FACTORY/R&D/logs/factory-previous-live-ref"
git -C "$LIVE" merge --ff-only "$NEXT_BRANCH"
echo "factory-promote: live now at $(git -C "$LIVE" rev-parse --short HEAD)"

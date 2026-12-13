#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh: decision-page live mode, end to end.
#
# Two layers. test/serve.test.mjs (node --test) drives serve.mjs over HTTP and
# the command line: health, the answers round trip, what it refuses, --read,
# --stop, --detach. test/live.render.mjs opens the real templates in a browser
# through the server and clicks. The second needs Playwright; without it the
# layer is reported as skipped, not as passed.
set -uo pipefail
HERE="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
cd "$HERE" || exit 1

pass=0; fail=0

out="$(node --test --test-timeout=60000 test/serve.test.mjs 2>&1)"; rc=$?
p="$(printf '%s\n' "$out" | sed -n 's/^ℹ pass \([0-9]*\)$/\1/p')"
f="$(printf '%s\n' "$out" | sed -n 's/^ℹ fail \([0-9]*\)$/\1/p')"
pass=$((pass + ${p:-0})); fail=$((fail + ${f:-0}))
if [ "$rc" -ne 0 ]; then
	printf '%s\n' "$out" | grep -E '^(✖|  ✖)|Error|expected|actual' | head -40
	[ "${f:-0}" -eq 0 ] && fail=$((fail + 1))
else
	printf '  ok: serve.test.mjs (%s tests)\n' "${p:-0}"
fi

# Playwright: PLAYWRIGHT_DIR, else this directory's node_modules, else the global install.
if [ -z "${PLAYWRIGHT_DIR:-}" ] && ! node -e "require.resolve('playwright/package.json')" >/dev/null 2>&1; then
	g="$(npm root -g 2>/dev/null)/playwright"
	[ -f "$g/index.mjs" ] && export PLAYWRIGHT_DIR="$g"
fi
if [ -n "${PLAYWRIGHT_DIR:-}" ] || node -e "require.resolve('playwright/package.json')" >/dev/null 2>&1; then
	out="$(node test/live.render.mjs 2>&1)"; rc=$?
	p="$(printf '%s\n' "$out" | sed -n 's/^live\.render: \([0-9]*\) passed, \([0-9]*\) failed$/\1/p')"
	f="$(printf '%s\n' "$out" | sed -n 's/^live\.render: \([0-9]*\) passed, \([0-9]*\) failed$/\2/p')"
	pass=$((pass + ${p:-0})); fail=$((fail + ${f:-0}))
	if [ "$rc" -ne 0 ]; then printf '%s\n' "$out" | tail -30; [ -z "$f" ] && fail=$((fail + 1)); else printf '  ok: live.render.mjs (%s checks)\n' "${p:-0}"; fi
else
	printf '  skipped: live.render.mjs (Playwright not resolvable; set PLAYWRIGHT_DIR)\n'
fi

printf 'decision-page: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

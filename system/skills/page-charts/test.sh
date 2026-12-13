#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh: page-charts, renderer and browser.
#
# test/chart.test.mjs (node --test) renders every example and checks the SVG,
# highlight, escaping, errors and the runtime source. test/gallery.render.mjs
# opens the gallery in a browser in all five modes; test/transition.render.mjs
# freezes transitions halfway. Those two need Playwright; without it the layer is reported as skipped, not as passed.
set -uo pipefail
HERE="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
cd "$HERE" || exit 1
fail=0

out="$(node --test test/chart.test.mjs 2>&1)"; rc=$?
p="$(printf '%s\n' "$out" | sed -n 's/^ℹ pass \([0-9]*\)$/\1/p')"
if [ "$rc" -ne 0 ]; then printf '%s\n' "$out" | grep -E '✖|Error|expected|actual' | head -40; fail=1
else printf '  ok: chart.test.mjs (%s tests)\n' "${p:-0}"; fi

if [ -z "${PLAYWRIGHT_DIR:-}" ] && ! node -e "require.resolve('playwright/package.json')" >/dev/null 2>&1; then
	g="$(npm root -g 2>/dev/null)/playwright"
	[ -f "$g/index.mjs" ] && export PLAYWRIGHT_DIR="$g"
fi
if [ -n "${PLAYWRIGHT_DIR:-}" ] || node -e "require.resolve('playwright/package.json')" >/dev/null 2>&1; then
	for t in gallery transition; do
		out="$(node "test/$t.render.mjs" 2>&1)"; rc=$?
		if [ "$rc" -ne 0 ]; then printf '%s\n' "$out" | tail -30; fail=1; else printf '  ok: %s\n' "$(printf '%s\n' "$out" | tail -1)"; fi
	done
else
	printf '  skipped: gallery.render.mjs, transition.render.mjs (Playwright not resolvable; set PLAYWRIGHT_DIR)\n'
fi
exit "$fail"

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh: review-list, unit and browser.
#
# node --test runs test/: the parser, ids, export and apply (checklist.test.mjs), the build and
# read commands (cli.test.mjs), and the page in a browser (review.browser.test.mjs). The browser
# layer needs Puppeteer: PUPPETEER_MODULE, else a global install (npm root -g), else it is
# reported as skipped, not as passed.
set -uo pipefail
HERE="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
cd "$HERE" || exit 1

if [ -z "${PUPPETEER_MODULE:-}" ]; then
	g="$(npm root -g 2>/dev/null)"
	# Puppeteer itself, else the newest one a globally installed tool vendors: an older
	# vendored copy (24.x) times out on the ask-note browser test.
	if [ -f "$g/puppeteer/package.json" ]; then
		export PUPPETEER_MODULE="$g/puppeteer"
	else
		c="$(for p in "$g"/*/node_modules/puppeteer; do
			[ -f "$p/package.json" ] && printf '%s %s\n' "$(node -p "require('$p/package.json').version")" "$p"
		done | sort -V | tail -1 | cut -d' ' -f2-)"
		[ -n "$c" ] && export PUPPETEER_MODULE="$c"
	fi
fi

out="$(node --test --test-timeout=60000 test/ 2>&1)"; rc=$?
p="$(printf '%s\n' "$out" | sed -n 's/^ℹ pass \([0-9]*\)$/\1/p')"
f="$(printf '%s\n' "$out" | sed -n 's/^ℹ fail \([0-9]*\)$/\1/p')"
s="$(printf '%s\n' "$out" | sed -n 's/^ℹ skipped \([0-9]*\)$/\1/p')"
if [ "$rc" -ne 0 ]; then
	printf '%s\n' "$out" | grep -E '^(✖|  ✖)|Error|expected|actual' | head -40
	[ "${f:-0}" -eq 0 ] && f=1
fi
[ "${s:-0}" -gt 0 ] && printf '  skipped: %s browser test(s) (Puppeteer not found; set PUPPETEER_MODULE)\n' "$s"
printf 'review-list: %d passed, %d failed\n' "${p:-0}" "${f:-0}"
[ "${f:-0}" -eq 0 ] && [ "$rc" -eq 0 ]

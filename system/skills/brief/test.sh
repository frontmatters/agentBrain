#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh: brief, structural contract.
#
# brief is text only, so its contract is its shape: the frontmatter an agent
# reads to pick it, the six parts in order, the writing rules and the hand-offs
# to brain-explain / decision-page / deep-dive. A brief that loses a part is the
# failure this guards against: the honest-caveat part is the first to go.
set -uo pipefail
HERE="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
F="$HERE/SKILL.md"
pass=0; fail=0
ok()  { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$1"; }
has() { if grep -qF -- "$2" "$F" 2>/dev/null; then ok; else bad "$1 (missing: $2)"; fi; }

[ -f "$F" ] && ok || bad "SKILL.md exists"
has "frontmatter name"        "name: brief"
grep -qE '^description: .{80,}' "$F" 2>/dev/null && ok || bad "description of 80+ chars on one line"

# The six parts, in this order.
prev=0
for h in "### 1. What it is" "### 2. What we found" "### 3. The options" \
         "### 4. What it costs" "### 5. Honest caveat" "### 6. Advice and decision"; do
	n="$(grep -nF -- "$h" "$F" 2>/dev/null | head -1 | cut -d: -f1)"
	if [ -z "$n" ]; then bad "part present: $h"
	elif [ "$n" -le "$prev" ]; then bad "part in order: $h"
	else ok; prev="$n"; fi
done

has "section: when"           "## When to use"
has "section: writing rules"  "## Writing rules"
has "section: hand-offs"      "## Hand-offs"
has "section: example"        "## Example"
has "rule: not measured"      "not measured"
has "rule: one screen"        "One screen"
has "rule: unexplained terms" "does not explain"
has "rule: keep unclear options" "never drop an option"
has "hand-off brain-explain"  "brain-explain"
has "hand-off decision-page"  "decision-page"
has "hand-off deep-dive"      "deep-dive"

lines="$(wc -l < "$F" 2>/dev/null || echo 0)"
[ -f "$F" ] && [ "$lines" -le 170 ] && ok || bad "SKILL.md stays short (<=170 lines, has $lines)"

printf 'brief: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]

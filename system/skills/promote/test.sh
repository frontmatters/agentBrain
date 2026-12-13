#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh — promote's experimental gate.
# A skill or add-on with an `experimental:` block needs 2 recorded uses to be
# promoted from the vault to system/; with fewer it is refused and nothing
# moves, unless the owner passes --allow-experimental. On promotion the block
# is removed (the artifact graduates); the rest of the frontmatter stays.
# Runs against a throwaway brain and vault; the real ones are never touched.
# PROMOTE_BIN overrides the script under test (negative control).
set -uo pipefail

HERE="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
BIN="${PROMOTE_BIN:-$HERE/bin/promote}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
B="$TMP/brain"; V="$TMP/vault"
mkdir -p "$B/system/skills" "$B/system/addons" "$V/skills" "$V/addons" "$TMP/home"
: > "$B/system/rules.md"
# The script dispatches on its own name; run a copy so the fixture brain (no
# scripts/lib) is used, never the checkout it lives in.
mkdir -p "$TMP/bin"; cp "$BIN" "$TMP/bin/promote"

pass=0; fail=0
ok()  { echo "  PASS: $1"; pass=$((pass+1)); }
bad() { echo "  FAIL: $1" >&2; fail=$((fail+1)); }

fm() {  # <file> <frontmatter lines...>
	local f="$1"; shift
	mkdir -p "$(dirname "$f")"
	{ echo "---"; for l in "$@"; do echo "$l"; done; echo "---"; echo "# body"; } > "$f"
}
run() { env -i PATH="$PATH" HOME="$TMP/home" BRAIN_DIR="$B" AGENTBRAIN_VAULT="$V" bash "$TMP/bin/promote" "$@" 2>&1; }

# 1 use: refused, nothing moves.
fm "$V/skills/once/SKILL.md" "name: once" "description: x" \
	"experimental:" "  since: 2026-01-02" "  uses:" "    - first-study" "related: [other]"
out="$(run "$V/skills/once")"; rc=$?
[ "$rc" = 1 ] && ok "1 use is refused" || bad "1 use rc=$rc: $out"
printf '%s\n' "$out" | grep -qF "experimental with 1 recorded use(s); promotion needs 2" \
	&& ok "refusal names the 2-uses rule" || bad "refusal text: $out"
printf '%s\n' "$out" | grep -qF -- "--allow-experimental" \
	&& ok "refusal names the owner override" || bad "override not named: $out"
[ -f "$V/skills/once/SKILL.md" ] && [ ! -e "$B/system/skills/once" ] \
	&& ok "a refused promote moves nothing" || bad "refused promote moved files"

# --allow-experimental: promoted, block removed, other fields kept.
out="$(run "$V/skills/once" --allow-experimental)"; rc=$?
[ "$rc" = 0 ] && ok "--allow-experimental promotes" || bad "override rc=$rc: $out"
f="$B/system/skills/once/SKILL.md"
if [ -f "$f" ] && ! grep -qE '^experimental:|first-study|^  since:' "$f" \
	&& grep -q '^related: \[other\]$' "$f" && grep -q '^description: x$' "$f" && grep -q '^# body$' "$f"; then
	ok "the experimental block is removed, the rest stays"
else
	bad "graduated SKILL.md wrong: $(cat "$f" 2>/dev/null)"
fi

# 2 uses (flow list): promoted without override.
fm "$V/skills/twice/SKILL.md" "name: twice" "description: y" \
	"experimental:" "  since: 2026-01-02" "  uses: [first-study, second-study]" "  promote_when: done"
out="$(run "$V/skills/twice")"; rc=$?
[ "$rc" = 0 ] && ok "2 uses are promoted" || bad "2 uses rc=$rc: $out"
grep -qE '^experimental:|promote_when' "$B/system/skills/twice/SKILL.md" \
	&& bad "block left in a promoted skill" || ok "a proven experiment graduates"

# An add-on whose block sits in its manifest: gated too.
fm "$V/addons/trial/manifest.md" "id: trial" "kind: framework" "experimental:" "  since: 2026-01-02" "  uses: []"
out="$(run "$V/addons/trial")"; rc=$?
[ "$rc" = 1 ] && [ -f "$V/addons/trial/manifest.md" ] && ok "an add-on manifest block is gated" || bad "addon rc=$rc: $out"

# Not experimental: unaffected.
fm "$V/skills/plain/SKILL.md" "name: plain" "description: z"
printf '```yaml\nexperimental:\n  since: 2026-01-02\n  uses: []\n```\n' >> "$V/skills/plain/SKILL.md"
out="$(run "$V/skills/plain")"; rc=$?
[ "$rc" = 0 ] && [ -f "$B/system/skills/plain/SKILL.md" ] && ok "a plain skill (block only in its body) promotes as before" || bad "plain rc=$rc: $out"

# Demote is not gated and adds nothing (the script dispatches on its name).
out="$(env -i PATH="$PATH" HOME="$TMP/home" BRAIN_DIR="$B" AGENTBRAIN_VAULT="$V" bash -c 'cp "$1" "$(dirname "$1")/demote"; bash "$(dirname "$1")/demote" "$2"' _ "$TMP/bin/promote" "$B/system/skills/plain" 2>&1)"; rc=$?
[ "$rc" = 0 ] && [ -f "$V/skills/plain/SKILL.md" ] \
	&& [ -z "$(awk '/^---/{n++} n==1&&/^experimental:/' "$V/skills/plain/SKILL.md")" ] \
	&& ok "demote is not gated" || bad "demote rc=$rc: $out"

# The docs describe the gate.
grep -q -- '--allow-experimental' "$HERE/SKILL.md" && grep -q 'experimental:' "$HERE/SKILL.md" \
	&& ok "SKILL.md documents the gate" || bad "SKILL.md lacks the experimental gate"

echo "promote test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

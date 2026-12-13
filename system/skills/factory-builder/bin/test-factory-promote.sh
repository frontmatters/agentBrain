#!/usr/bin/env bash
# test-factory-promote.sh — promote and rollback read the lanes through the
# shared profile normalizer, so a composite factory (lanes under `framework`)
# promotes and rolls back the same way as a standard one.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ok: $1"; }
bad() { fail=$((fail+1)); echo "  FAIL: $1" >&2; }
g() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

# A copy of bin/ with factory-check.sh stubbed: this test is about which lanes
# promote and rollback resolve, not about the doctor's full gate.
cp -R "$HERE" "$T/bin"
# The stub records FACTORY_PROMOTE: the gate must know it runs for a promotion,
# or its live-lane checks block the step that fixes them.
printf '#!/usr/bin/env bash\nprintf "%%s" "${FACTORY_PROMOTE:-}" > "%s/promote-flag"\nexit 0\n' "$T" > "$T/bin/factory-check.sh"; chmod +x "$T/bin/factory-check.sh"

for profile in standard composite; do
  F="$T/$profile.factory"; mkdir -p "$F/R&D/logs"
  mkdir -p "$F/tool-dev" && g -C "$F/tool-dev" init -q -b main
  g -C "$F/tool-dev" commit -q --allow-empty -m one
  g -C "$F/tool-dev" worktree add -q -b next "$F/tool-next"
  g -C "$F/tool-dev" worktree add -q -b live "$F/tool"
  lanes="$(printf '{"dev":"%s/tool-dev","next":"%s/tool-next","live":"%s/tool"}' "$F" "$F" "$F")"
  if [ "$profile" = standard ]; then
    printf '{"project":"tool","lanes":%s}\n' "$lanes" > "$F/factory.json"
  else
    printf '{"profile":"composite","project":"tool","framework":%s,"releases":{"root":"releases"}}\n' "$lanes" > "$F/factory.json"
  fi
  base="$(git -C "$F/tool" rev-parse HEAD)"
  g -C "$F/tool-dev" commit -q --allow-empty -m two
  g -C "$F/tool-next" merge -q --ff-only main
  want="$(git -C "$F/tool-next" rev-parse HEAD)"

  if (cd "$F" && FACTORY_PATH="$F" bash "$T/bin/factory-promote.sh" >"$T/out" 2>&1) \
     && [ "$(git -C "$F/tool" rev-parse HEAD)" = "$want" ]; then
    ok "$profile: promote moved live to next"
  else bad "$profile: promote: $(tail -3 "$T/out")"; fi
  if [ "$( { tr -d "[:space:]" < "$F/R&D/logs/factory-previous-live-ref"; } 2>/dev/null)" = "$base" ]; then
    ok "$profile: promote recorded the previous live ref"
  else bad "$profile: previous live ref not recorded"; fi
  if [ "$(cat "$T/promote-flag" 2>/dev/null)" = 1 ]; then
    ok "$profile: the gate ran with FACTORY_PROMOTE=1"
  else bad "$profile: the gate did not get FACTORY_PROMOTE=1"; fi

  if (cd "$F" && FACTORY_PATH="$F" bash "$T/bin/factory-rollback.sh" --confirm >"$T/out" 2>&1) \
     && [ "$(git -C "$F/tool" rev-parse HEAD)" = "$base" ]; then
    ok "$profile: rollback returned live to the previous ref"
  else bad "$profile: rollback: $(tail -3 "$T/out")"; fi
done

# A factory without a live lane is refused with a message, not a Python trace.
F="$T/composite.factory"
printf '{"profile":"composite","project":"tool","framework":{"dev":"tool-dev","next":"tool-next"},"releases":{"root":"releases"}}\n' > "$F/factory.json"
if (cd "$F" && FACTORY_PATH="$F" bash "$T/bin/factory-rollback.sh" --confirm >"$T/out" 2>&1); then
  bad "rollback without a live lane passed"
elif grep -q 'no live lane' "$T/out"; then ok "rollback without a live lane: refused"
else bad "rollback without a live lane: $(tail -2 "$T/out")"; fi
if (cd "$F" && FACTORY_PATH="$F" bash "$T/bin/factory-promote.sh" >"$T/out" 2>&1); then
  bad "promote without a live lane passed"
elif grep -q 'no live lane' "$T/out"; then ok "promote without a live lane: refused"
else bad "promote without a live lane: $(tail -2 "$T/out")"; fi

echo "test-factory-promote: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

#!/usr/bin/env bash
# test-factory-health.sh — deliverables, the private-origin backup and lane
# drift, as factory-doctor.sh reports them (bin/factory-health.py), for the
# standard and the composite profile. Temp git repos only; no network.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd -P)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ok: $1"; }
bad() { fail=$((fail+1)); echo "  FAIL: $1" >&2; }
g() { git -c user.name=t -c user.email=t@example.invalid "$@"; }
health() { python3 "$HERE/factory-health.py" "$1" > "$T/out" 2>&1; }
has()  { if grep -qF -- "$2" "$T/out"; then ok "$1"; else bad "$1: expected '$2' in: $(cat "$T/out")"; fi; }
hasnt(){ if grep -qF -- "$2" "$T/out"; then bad "$1: unexpected '$2' in: $(cat "$T/out")"; else ok "$1"; fi; }
# set_json FACTORY [JQ-ARGS...] FILTER: edit factory.json in place.
set_json() { local f="$1"; shift; jq "$@" "$f/factory.json" > "$f/f.new" && mv "$f/f.new" "$f/factory.json"; }

# make_factory DIR PROFILE: dev on main with next and live worktrees, all at one commit.
make_factory() {
  local F="$1" profile="$2" lanes
  mkdir -p "$F/R&D/logs" "$F/releases" "$F/tool-dev/web"
  g -C "$F/tool-dev" init -q -b main
  echo 'site' > "$F/tool-dev/web/index.html"
  g -C "$F/tool-dev" add -A && g -C "$F/tool-dev" commit -q -m one
  g -C "$F/tool-dev" worktree add -q -b next "$F/tool-next"
  g -C "$F/tool-dev" worktree add -q -b live "$F/tool"
  lanes="$(printf '{"dev":"%s/tool-dev","next":"%s/tool-next","live":"%s/tool"}' "$F" "$F" "$F")"
  if [ "$profile" = standard ]; then
    printf '{"project":"tool","lanes":%s,"commands":{"test":"true"}}\n' "$lanes" > "$F/factory.json"
  else
    printf '{"profile":"composite","project":"tool","framework":%s,"releases":{"root":"releases"}}\n' "$lanes" > "$F/factory.json"
  fi
  # A private origin as a backup: a local bare repository, never the network.
  g init -q --bare "$F/origin.git"
  g -C "$F/tool-dev" remote add origin "$F/origin.git"
  g -C "$F/tool-dev" push -q -u origin main 2>/dev/null
}

for profile in standard composite; do
  echo "== $profile"
  F="$T/$profile.factory"; make_factory "$F" "$profile"

  # -- a healthy factory: nothing to report
  health "$F"
  if [ ! -s "$T/out" ]; then ok "$profile: healthy factory reports nothing"; else bad "$profile: healthy factory: $(cat "$T/out")"; fi

  # -- deliverables: a valid block, path checked in the lane named by `from`
  set_json "$F" '.deliverables = [
    {"id":"site","kind":"site","path":"web","channel":"static host","from":"next","deploy":"host deploy <next>/web"},
    {"id":"app","kind":"app","path":"native","from":"live"}]'
  health "$F"
  has   "$profile: path missing in its lane WARNs" "WARN deliverable 'app': path 'native' does not exist in the live lane"
  FACTORY_PROMOTE=1 health "$F"
  hasnt "$profile: during a promotion a path missing in live does not WARN" "WARN deliverable 'app': path 'native' does not exist in the live lane"
  has   "$profile: during a promotion a path missing in live is a NOTE" "NOTE deliverable 'app': path 'native' in live is checked after the promotion"
  health "$F"
  hasnt "$profile: path present in its lane is quiet" "deliverable 'site': path"
  hasnt "$profile: deploy with a <next> placeholder is not dev" "names the dev lane"

  # -- deliverables: deploy names the dev lane while shipping from next or live
  for deploy in "host deploy $F/tool-dev/web" "cd tool-dev/web && host deploy ." "host deploy --lane dev"; do
    set_json "$F" --arg d "$deploy" '.deliverables = [{"id":"site","path":"web","from":"next","deploy":$d}]'
    health "$F"
    has "$profile: deploy '$deploy' from next WARNs" "WARN deliverable 'site' ships from next, but its deploy command names the dev lane"
  done
  set_json "$F" --arg d "host deploy $F/tool-dev/web" '.deliverables = [{"id":"site","path":"web","from":"dev","deploy":$d}]'
  health "$F"
  hasnt "$profile: a dev deliverable may deploy from dev" "names the dev lane"
  set_json "$F" '.deliverables = [{"id":"site","path":"web","from":"next","deploy":"host deploy ./tool-developer/web"}]'
  health "$F"
  hasnt "$profile: a lookalike directory name is not the dev lane" "names the dev lane"

  # -- deliverables: schema errors FAIL
  set_json "$F" '.deliverables = {"id":"x"}'
  health "$F"; has "$profile: deliverables must be an array" "FAIL deliverables must be an array"
  set_json "$F" '.deliverables = [
    {"path":"web","from":"next"},
    {"id":"a","path":"web","from":"next"},
    {"id":"a","path":"web","from":"next"},
    {"id":"b","path":"/abs/web","from":"next"},
    {"id":"c","path":"web","from":"prod"},
    {"id":"d","path":"web","from":"next","kind":"daemon"},
    {"id":"e","from":"next"},
    {"id":"f","path":"web","from":"next","deploi":"typo","//":"comments are allowed"},
    {"id":"h","path":"web","from":"next","deploy":["not","text"]},
    "not an object"]'
  health "$F"
  has "$profile: id is required" "FAIL deliverables[0]: id is required"
  has "$profile: id is unique" "FAIL deliverable 'a': id is not unique"
  has "$profile: path is relative" "FAIL deliverable 'b': path must be relative"
  has "$profile: from is a lane" "FAIL deliverable 'c': from is required and must be dev, next or live"
  has "$profile: kind is from the list" "FAIL deliverable 'd': kind must be one of app, site, package, other"
  has "$profile: path is required" "FAIL deliverable 'e': path is required"
  has "$profile: unknown key FAILs" "FAIL deliverable 'f': unknown key 'deploi'"
  hasnt "$profile: // comment keys are allowed" "unknown key '//'"
  has "$profile: commands are text" "FAIL deliverable 'h': deploy must be text"
  has "$profile: an item is an object" "FAIL deliverables[9] must be an object"
  set_json "$F" 'del(.deliverables)'

  # -- backup: dev ahead of its upstream (no fetch), then pushed
  g -C "$F/tool-dev" commit -q --allow-empty -m two
  health "$F"; has "$profile: dev ahead of upstream WARNs" "WARN dev branch 'main' is 1 commit(s) ahead of origin/main"
  g -C "$F/tool-dev" push -q origin main 2>/dev/null
  health "$F"; hasnt "$profile: pushed dev is quiet" "ahead of"
  # The dev checkout on a feature branch still measures main.
  g -C "$F/tool-dev" switch -q -c feat/x && g -C "$F/tool-dev" commit -q --allow-empty -m feature
  health "$F"; hasnt "$profile: a feature branch does not count as unpushed main" "ahead of"
  g -C "$F/tool-dev" switch -q main
  # A branch without an upstream is not judged.
  g -C "$F/tool-dev" branch -q --unset-upstream main
  g -C "$F/tool-dev" commit -q --allow-empty -m three
  health "$F"; hasnt "$profile: no upstream, no ahead check" "ahead of"

  # -- backup: no origin, and the opt-out
  g -C "$F/tool-dev" remote remove origin
  health "$F"; has "$profile: no origin WARNs" "WARN dev lane repository has no 'origin' remote"
  set_json "$F" '.backup = {"origin":"none","reason":"client code stays on this machine"}'
  health "$F"
  has   "$profile: opt-out prints its reason as NOTE" "NOTE backup: no origin remote by choice (client code stays on this machine)"
  hasnt "$profile: opt-out silences the origin warning" "WARN dev lane repository"
  set_json "$F" '.backup = {"origin":"none"}'
  health "$F"
  has "$profile: opt-out without a reason WARNs" "WARN backup.origin is 'none' without a reason"
  has "$profile: opt-out without a reason does not silence" "WARN dev lane repository has no 'origin' remote"
  set_json "$F" '.backup = {"origin":"none","reason":"local only"}'

  # -- lane drift: next behind dev, live behind next
  health "$F"; hasnt "$profile: within the default limit is quiet" "lane drift"
  set_json "$F" '.laneDrift = {"maxBehind": 1}'
  health "$F"; has "$profile: next behind dev beyond maxBehind WARNs" "WARN lane drift: next is 2 commits behind dev (main); the limit is 1"
  hasnt "$profile: live level with next is quiet" "live is"
  g -C "$F/tool-next" merge -q --ff-only main
  health "$F"
  hasnt "$profile: next caught up is quiet" "next is"
  has "$profile: live behind next beyond maxBehind WARNs" "WARN lane drift: live is 2 commits behind next; the limit is 1"
  # During a promotion the live-lane checks must not block the step that fixes them.
  FACTORY_PROMOTE=1 health "$F"
  hasnt "$profile: during a promotion live drift does not WARN" "WARN lane drift: live is"
  has "$profile: during a promotion live drift is a NOTE" "NOTE lane drift: live against next is not checked during a promotion"
  # -- lane drift by age: tested work waiting in next for longer than maxDays
  set_json "$F" '.laneDrift = {"maxBehind": 50, "maxDays": 14}'
  health "$F"; hasnt "$profile: work in next for under maxDays is quiet" "not live for"
  GIT_COMMITTER_DATE="$(python3 -c 'import datetime as d; print((d.datetime.now() - d.timedelta(days=20)).strftime("%Y-%m-%dT%H:%M:%S"))')" g -C "$F/tool-dev" commit -q --allow-empty -m old-fix
  g -C "$F/tool-next" merge -q --ff-only main
  health "$F"; has "$profile: work in next older than maxDays WARNs" "WARN lane drift: next has had work that is not live for 20 days"
  set_json "$F" '.laneDrift = {"maxBehind": 50, "maxDays": null}'
  health "$F"; hasnt "$profile: maxDays null turns the age check off" "not live for"
  set_json "$F" '.laneDrift = {"maxBehind": 50, "maxDays": "two weeks"}'
  health "$F"; has "$profile: a bad maxDays FAILs" "FAIL laneDrift.maxDays must be a whole number"
  set_json "$F" '.laneDrift = {"maxBehind": 1}'
  g -C "$F/tool" merge -q --ff-only next
  health "$F"; hasnt "$profile: all lanes level is quiet" "lane drift"
  set_json "$F" '.laneDrift = {"maxBehind": "ten"}'
  health "$F"; has "$profile: a bad maxBehind FAILs" "FAIL laneDrift.maxBehind must be a whole number"
  set_json "$F" '.laneDrift = {"maxBehind": 1}'
done

# -- composite: framework.devBranch names the dev branch
F="$T/composite.factory"
g -C "$F/tool-dev" branch -q -m main trunk
set_json "$F" '.framework.devBranch = "trunk"'
for _ in 1 2 3; do g -C "$F/tool-dev" commit -q --allow-empty -m more; done
health "$F"; has "composite: framework.devBranch is the dev branch" "WARN lane drift: next is 3 commits behind dev (trunk)"

# -- composite: a separate-repo live is measured from its recorded source commit
L="$T/separate-live"; mkdir -p "$L"; g -C "$L" init -q -b main; g -C "$L" commit -q --allow-empty -m deploy
set_json "$F" --arg l "$L" '.framework.live = $l | .lanePolicy = {"live":"separate-repo"}'
health "$F"; has "composite: separate live without a source commit is not measured" "NOTE lane drift: live and next cannot be compared"
g -C "$L" config factory.sourceCommit "$(git -C "$F/tool-dev" rev-list --max-parents=0 HEAD)"
g -C "$F/tool-next" merge -q --ff-only trunk
health "$F"; has "composite: separate live is measured from factory.sourceCommit" "WARN lane drift: live is 6 commits behind next"

# -- lanes that are absent or not git: skipped, no crash
N="$T/plain.factory"; mkdir -p "$N/dev" "$N/next"
printf '{"project":"plain","lanes":{"dev":"dev","next":"next","live":"missing"}}\n' > "$N/factory.json"
if health "$N" && [ ! -s "$T/out" ]; then ok "non-git and missing lanes are skipped"; else bad "non-git lanes: $(cat "$T/out")"; fi

# -- the doctor: WARN counts, NOTE does not, deliverables replace the distribution note
F="$T/standard.factory"
set_json "$F" 'del(.laneDrift)'
bash "$HERE/factory-doctor.sh" --factory "$F" > "$T/out" 2>&1
has   "doctor: the opt-out NOTE is shown" "NOTE backup: no origin remote by choice (local only)"
has   "doctor: no distribution and no deliverables is noted" "factory.json has no distribution block"
set_json "$F" '.deliverables = [{"id":"site","path":"web","from":"next"}]'
bash "$HERE/factory-doctor.sh" --factory "$F" > "$T/out" 2>&1
hasnt "doctor: deliverables replace the distribution note" "no distribution block"
w1="$(sed -n 's/.*[( ]\([0-9]*\) warning(s).*/\1/p' "$T/out")"
set_json "$F" 'del(.backup)'
bash "$HERE/factory-doctor.sh" --factory "$F" > "$T/out" 2>&1
has   "doctor: a missing origin is a WARN" "WARN dev lane repository has no 'origin' remote"
w2="$(sed -n 's/.*[( ]\([0-9]*\) warning(s).*/\1/p' "$T/out")"
if [ -n "$w1" ] && [ "$w2" = "$((w1+1))" ]; then ok "doctor: WARN counts as a warning, the opt-out NOTE does not"; else bad "doctor warning counts: opt-out=$w1 no-origin=$w2"; fi
set_json "$F" '.deliverables = [{"id":"site","from":"next"}]'
if bash "$HERE/factory-doctor.sh" --factory "$F" > "$T/out" 2>&1; then bad "doctor: a deliverables schema error passed"
else has "doctor: a deliverables schema error FAILs" "FAIL deliverable 'site': path is required"; fi

echo "test-factory-health: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

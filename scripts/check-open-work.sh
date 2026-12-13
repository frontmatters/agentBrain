#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-open-work.sh: surface git work that never came back to the default branch.
#
# The git working rules (pointer block) send every session into its own worktree
# and end it merged or parked. A session that is cut off, or a model that ignores
# the rules, leaves work behind anyway, and only the next session start can catch
# that. This detector runs the still-needed addon over every repo under its scan
# roots, once per loop tick, so the startup context shows it for every agent.
#
#   bash scripts/check-open-work.sh          # still-needed's own report
#   bash scripts/check-open-work.sh --json   # findings for capture-findings.sh
#
# Findings:
#   medium  a shared checkout (default branch or a lane) has uncommitted changes
#           or a branch not merged into the default branch, older than stale_days
#   medium  commits older than OPEN_WORK_UNPUSHED_HOURS (default 4) that are neither
#           on origin nor held in refs/backup/<host> (still-needed --fetch tells)
#   low     a younger unmerged branch; a worktree whose branch is already merged
# Commits a backup job holds in refs/backup ("backed up, not pushed") are not a finding.
# Uncommitted changes on a feature branch are work in progress, not a finding.
# STILL_NEEDED_BIN overrides the command (tests point it at a stand-in).
set -uo pipefail
ROOT="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.." && pwd)"
# shellcheck source=scripts/lib/addons-path.sh
. "$ROOT/scripts/lib/addons-path.sh"
BIN="${STILL_NEEDED_BIN:-$(addon_dir still-needed)/bin/still-needed}"
[ "${1:-}" = --json ] || exec python3 "$BIN" git --all

TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
# A failed scan exits non-zero, so capture-findings keeps the previous findings.
python3 "$BIN" git --all --json > "$TMP" || { echo "check-open-work: still-needed failed" >&2; exit 1; }
OPEN_WORK_UNPUSHED_HOURS="${OPEN_WORK_UNPUSHED_HOURS:-4}" python3 - "$TMP" <<'PY'
import datetime, fnmatch, json, os, sys
LANES = ["main", "master", "develop", "dev", "next", "live", "release/*", "*-dev", "*-next", "*-live"]
data = json.load(open(sys.argv[1]))
findings = []
for r in data.get("git", []):
    repo, branch = r["repo"], r.get("branch", "")
    shared = any(fnmatch.fnmatch(branch, p) for p in LANES)
    dirty = [f for f in r["findings"] if f["kind"] == "uncommitted"]
    if shared and dirty:
        findings.append({"id": f"open-work:dirty-shared:{repo}", "severity": "medium", "file": repo,
            "count": len(dirty),
            "message": f"{repo} ({branch}): {len(dirty)} uncommitted file(s) in a shared checkout",
            "suggested_action": f"find whose work it is; commit it on a branch, never on {branch}"})
    hours = int(os.environ.get("OPEN_WORK_UNPUSHED_HOURS", "4"))
    loose = [f for f in r["findings"] if f["kind"] == "unpushed-commit" and f.get("verdict") != "LIKELY RESOLVED"
             and not f.get("backed_up") and f.get("age_hours", 0) >= hours]
    if loose:
        oldest = max(f["age_hours"] for f in loose)
        findings.append({"id": f"open-work:unpushed:{repo}:{branch}", "severity": "medium", "file": repo,
            "count": len(loose), "age_days": oldest // 24,
            "message": f"{repo} ({branch}): {len(loose)} commit(s) neither pushed nor backed up, oldest {oldest}h",
            "suggested_action": "push the branch, or let the backup job run; a repo on a public forge only is bundled, not pushed"})
    for f in r["findings"]:
        if f["kind"] == "unmerged-branch":
            findings.append({"id": f"open-work:unmerged:{repo}:{f['path']}",
                "severity": "medium" if f["verdict"] == "REVIEW" else "low",
                "age_days": f.get("age_days", 0),
                "file": repo, "message": f"{repo}: branch {f['path']}: {f['why']}",
                "suggested_action": "merge it, or park it with the park skill"})
        elif f["kind"] == "merged-worktree":
            findings.append({"id": f"open-work:merged-worktree:{f['path']}", "severity": "low",
                "file": f["path"], "message": f"{f['path']}: {f['why']}",
                "suggested_action": "git worktree remove, after lsof -a -d cwd shows nothing runs from it"})
print(json.dumps({"detector": "check-open-work",
    "run_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "measured": True, "findings": findings}))
PY

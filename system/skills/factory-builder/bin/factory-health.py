#!/usr/bin/env python3
"""Read-only shipping and lane health for factory-doctor.sh.

Prints one line per finding, prefixed FAIL, WARN or NOTE; the doctor counts
FAIL as an error and WARN as a warning, and prints NOTE without counting it
(an owner's recorded choice, such as a factory without an origin on purpose).

- deliverables: a schema error FAILs; a `path` missing in the lane named by
  `from` WARNs; a `deploy` command that names the dev lane while `from` is
  next or live WARNs.
- backup: the dev lane repository has an `origin` remote and the dev branch is
  not ahead of its upstream (no fetch; only when an upstream is configured).
  `"backup": {"origin": "none", "reason": "..."}` silences it.
- lane drift: next is at most `laneDrift.maxBehind` commits (default 50)
  behind dev's branch, and live at most that many behind next. Live also may
  not lag next for more than `laneDrift.maxDays` days (default 14), counted from
  the oldest commit in next that live lacks: a few tested commits, a security
  fix among them, stay under any commit limit yet should not wait for weeks.
  `"maxDays": null` turns the age check off.

"The dev branch" is `devBranch` (composite `framework.devBranch`, or a
top-level `devBranch`), else `main`, else `master`, else the checked-out branch.

Lanes come from factory-profile.py, so every check works for any profile.
"""
import importlib.util
import os
from pathlib import Path
import re
import subprocess
import sys
import time

DEFAULT_MAX_BEHIND = 50
DEFAULT_MAX_DAYS = 14


def load_profile(bin_dir):
    spec = importlib.util.spec_from_file_location("factory_profile", bin_dir / "factory-profile.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def git(lane, *args):
    """stdout of a git command in `lane`, or None when it fails."""
    try:
        result = subprocess.run(["git", "-C", str(lane), *args], capture_output=True, text=True, timeout=20)
    except (OSError, subprocess.SubprocessError):
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def is_git(lane):
    return bool(lane) and Path(lane).is_dir() and git(lane, "rev-parse", "--git-dir") is not None


def dev_branch(norm, dev):
    """The dev lane's integration branch: devBranch, else main, else master.

    The dev checkout may sit on a feature branch; drift and backup are about the
    branch work lands on. Without any of these, the checked-out branch counts.
    """
    for name in (norm.get("devBranch"), "main", "master"):
        if name and git(dev, "rev-parse", "--verify", "--quiet", f"refs/heads/{name}") is not None:
            return name
    return git(dev, "branch", "--show-current") or ""


def names_dev_lane(command, dev):
    """True when a deploy command visibly works from the dev lane.

    A deliberately simple text heuristic: the command contains the dev lane's
    absolute path, its ~-form, its directory name as a path segment, or the
    words `lane dev` / `--lane dev` / `lanes.dev`.
    """
    if re.search(r"(--lane[ =]|\blane[ =:]+|lanes\.)dev\b", command):
        return True
    if not dev:
        return False
    home = os.path.expanduser("~")
    forms = [dev]
    if dev.startswith(home + os.sep):
        forms.append("~" + dev[len(home):])
    if any(form in command for form in forms):
        return True
    name = re.escape(os.path.basename(dev.rstrip(os.sep)))
    return bool(name) and re.search(r"(^|[\s/'\"=])" + name + r"(/|[\s'\";]|$)", command) is not None


def promoting():
    """True while factory-promote.sh runs its gate: checks about the live lane would block the very step that fixes them."""
    return os.environ.get("FACTORY_PROMOTE") == "1"


def check_deliverables(norm, out):
    items = norm.get("deliverables")
    errors = norm["_profile"].deliverable_errors(items)
    for error in errors:
        out("FAIL", error)
    if errors or not items:
        return
    lanes, dev = norm["lanes"], norm["lanes"].get("dev") or ""
    for item in items:
        ident, lane_name = item["id"], item["from"]
        lane = lanes.get(lane_name)
        if lane and Path(lane).is_dir() and not (Path(lane) / item["path"]).exists():
            if lane_name == "live" and promoting():
                out("NOTE", f"deliverable '{ident}': path '{item['path']}' in live is checked after the promotion")
                continue
            out("WARN", f"deliverable '{ident}': path '{item['path']}' does not exist in the {lane_name} lane ({lane})")
        deploy = item.get("deploy") or ""
        if lane_name in ("next", "live") and deploy and names_dev_lane(deploy, dev):
            out("WARN", f"deliverable '{ident}' ships from {lane_name}, but its deploy command names the dev lane")


def check_backup(norm, out):
    backup = norm.get("backup")
    if isinstance(backup, dict) and backup.get("origin") == "none":
        reason = backup.get("reason")
        if isinstance(reason, str) and reason.strip():
            out("NOTE", f"backup: no origin remote by choice ({reason.strip()})")
            return
        out("WARN", "backup.origin is 'none' without a reason; add \"reason\" to record why there is no backup")
    dev = norm["lanes"].get("dev")
    if not is_git(dev):
        return
    if git(dev, "remote", "get-url", "origin") is None:
        out("WARN", "dev lane repository has no 'origin' remote; push it to a private origin as a backup, "
                    "or record \"backup\": {\"origin\": \"none\", \"reason\": \"...\"}")
        return
    branch = dev_branch(norm, dev)
    if not branch:
        return
    upstream = git(dev, "rev-parse", "--abbrev-ref", "--symbolic-full-name", f"{branch}@{{upstream}}")
    if not upstream:
        return
    ahead = git(dev, "rev-list", "--count", f"{upstream}..{branch}")
    if ahead and ahead.isdigit() and int(ahead) > 0:
        out("WARN", f"dev branch '{branch}' is {ahead} commit(s) ahead of {upstream}; push it so the backup is current")


def max_behind(norm, out):
    drift = norm.get("laneDrift")
    if drift is None:
        return DEFAULT_MAX_BEHIND
    value = drift.get("maxBehind") if isinstance(drift, dict) else None
    if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
        return value
    out("FAIL", "laneDrift.maxBehind must be a whole number of commits (0 or more)")
    return DEFAULT_MAX_BEHIND


def max_days(norm, out):
    """The age limit in days, or None when the factory turned it off."""
    drift = norm.get("laneDrift")
    if not isinstance(drift, dict) or "maxDays" not in drift:
        return DEFAULT_MAX_DAYS
    value = drift["maxDays"]
    if value is None:
        return None
    if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
        return value
    out("FAIL", "laneDrift.maxDays must be a whole number of days (0 or more), or null")
    return DEFAULT_MAX_DAYS


def waiting_days(repo, ahead_ref, behind_ref):
    """Days since the oldest commit in `ahead_ref` that `behind_ref` lacks; None when there is none."""
    stamps = git(repo, "log", "--format=%ct", f"{behind_ref}..{ahead_ref}")
    if not stamps:
        return None
    oldest = min(int(t) for t in stamps.split() if t.isdigit())
    return int((time.time() - oldest) // 86400)


def behind(repo, ahead_ref, behind_ref):
    """Commits in `ahead_ref` that `behind_ref` lacks, counted in `repo`; None when not comparable."""
    count = git(repo, "rev-list", "--count", f"{behind_ref}..{ahead_ref}")
    return int(count) if count and count.isdigit() else None


def check_drift(norm, out):
    limit = max_behind(norm, out)
    lanes = norm["lanes"]
    dev, nxt, live = lanes.get("dev"), lanes.get("next"), lanes.get("live")
    if not (is_git(dev) and is_git(nxt)):
        return
    dev_ref = dev_branch(norm, dev) or "HEAD"
    dev_sha, next_sha = git(dev, "rev-parse", dev_ref), git(nxt, "rev-parse", "HEAD")
    count = behind(dev, dev_sha, next_sha) if dev_sha and next_sha else None
    if count is None:
        out("NOTE", "lane drift: next and dev cannot be compared (not one repository); drift not measured")
    elif count > limit:
        out("WARN", f"lane drift: next is {count} commits behind dev ({dev_ref}); the limit is {limit} (laneDrift.maxBehind)")
    if not (is_git(live) and next_sha):
        return
    # A live lane that is a separate repository records the dev commit it copied.
    live_ref = git(live, "rev-parse", "HEAD")
    if norm.get("lanePolicy", {}).get("live") == "separate-repo":
        live_ref = git(live, "config", "factory.sourceCommit")
    if promoting():
        out("NOTE", "lane drift: live against next is not checked during a promotion; the promotion closes it")
        return
    count = behind(nxt, next_sha, live_ref) if live_ref else None
    if count is None:
        out("NOTE", "lane drift: live and next cannot be compared; drift not measured")
    elif count > limit:
        out("WARN", f"lane drift: live is {count} commits behind next; the limit is {limit} (laneDrift.maxBehind)")
    days_limit = max_days(norm, out)
    days = waiting_days(nxt, next_sha, live_ref) if (count and days_limit is not None) else None
    if days is not None and days > days_limit:
        out("WARN", f"lane drift: next has had work that is not live for {days} days ({count} commits); "
                    f"the limit is {days_limit} (laneDrift.maxDays). Promote it, or record why it waits")


def main():
    root, bin_dir = Path(sys.argv[1]).resolve(), Path(__file__).resolve().parent
    profile = load_profile(bin_dir)
    try:
        norm = profile.normalize(root)
    except (OSError, ValueError, TypeError, KeyError):
        return  # the doctor already failed on the profile itself
    norm["_profile"] = profile

    def out(level, message):
        print(f"{level} {message}")

    check_deliverables(norm, out)
    check_backup(norm, out)
    check_drift(norm, out)


if __name__ == "__main__":
    main()

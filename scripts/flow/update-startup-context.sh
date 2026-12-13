#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# update-startup-context.sh — aggregate vault/findings/*.json into one concise
# markdown summary at vault/sessions/startup-context.md. This is the SURFACE step
# (§3) of the self-improving-loop design: a single file every agent reads at
# session-start so it knows what's open in the brain without consuming the full
# findings JSON in the system prompt.
#
# Usage:
#   bash scripts/update-startup-context.sh
#
# Output: short markdown (target <30 lines, <500 chars) with aggregated counts
# per detector + per severity. Pointer to brain_findings_list for details.
#
# Exit codes:
#   0 — wrote (or no-op if nothing to surface)
#   1 — write failure

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
# shellcheck source=scripts/lib/vault.sh
. "$ROOT_DIR/scripts/lib/vault.sh"
FINDINGS_DIR="$VAULT_DIR/findings"
OUT_FILE="$VAULT_DIR/sessions/startup-context.md"
TMP_FILE="${OUT_FILE}.tmp.$$"

mkdir -p "$(dirname "$OUT_FILE")"

python3 - "$FINDINGS_DIR" "$OUT_FILE" "$TMP_FILE" "$ROOT_DIR" <<'PY'
import json, os, glob, sys, subprocess, shutil, re
from datetime import datetime, timezone
from collections import Counter

findings_dir, out_file, tmp_file, root_dir = sys.argv[1:5]

generated = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

files = sorted(glob.glob(os.path.join(findings_dir, "*.json"))) if os.path.isdir(findings_dir) else []

open_by_det = Counter()
open_by_sev = Counter()
auto_closed_by_det = Counter()
total_open = 0
total_closed = 0

for f in files:
    try:
        d = json.load(open(f))
    except (json.JSONDecodeError, OSError):
        continue
    det = d.get("detector") or os.path.basename(f).replace(".json", "")
    for finding in d.get("findings", []):
        status = finding.get("status", "open")
        sev = finding.get("severity", "unknown")
        if status == "open":
            total_open += 1
            open_by_det[det] += 1
            open_by_sev[sev] += 1
        elif status == "auto_closed":
            total_closed += 1
            auto_closed_by_det[det] += 1

# Compose the markdown — brief, scannable, no per-finding noise.
lines = []
lines.append("# agentBrain — session-start status")
lines.append("")
# Independently inspect the installed command and links; never invoke brain here.
home = os.environ.get("AGENTBRAIN_HOME") or os.environ["HOME"]
cli_dirs = ([os.path.join(home, "bin"), os.path.join(home, ".local", "bin")]
            if home == os.environ["HOME"] else [os.path.join(home, "bin")])
checkout = os.path.join(home, "agentBrain")
brain_script = os.path.join(checkout, "scripts", "brain.sh")
if not os.path.isfile(brain_script):
    brain_script = os.path.join(root_dir, "scripts", "brain.sh")
issues = []
command = shutil.which("brain")
if not command or os.path.realpath(command) != os.path.realpath(brain_script) or not os.path.isfile(os.path.realpath(command)):
    dest = os.path.join(next((d for d in cli_dirs if os.path.isdir(d)), cli_dirs[0]), "brain")
    issues.append(f"- `brain` on PATH is missing or does not resolve to the active brain.sh. Fix: `ln -sfn {brain_script} {dest}` (ensure {os.path.dirname(dest)} is on PATH).")
for directory in cli_dirs:
    if not os.path.isdir(directory):
        continue
    for link in sorted(glob.glob(os.path.join(directory, "*"))):
        if not os.path.islink(link):
            continue
        target = os.readlink(link)
        absolute = os.path.abspath(os.path.join(directory, target))
        # Include historical checkout paths as well as the stable alias/vault.
        if not any(part.startswith("agentBrain") for part in absolute.split(os.sep)):
            continue
        if os.path.exists(link):
            continue
        replacement = ""
        for marker in ("/scripts/", "/system/", "/vault/"):
            if marker in absolute:
                replacement = os.path.join(checkout, marker.strip("/"), absolute.split(marker, 1)[1])
                break
        if not replacement and os.path.basename(link) in ("brain", "agentbrain"):
            replacement = brain_script
        if replacement and os.path.isfile(replacement):
            fix = f"Fix: `ln -sfn {replacement} {link}`."
        else:
            fix = "Restore the missing target before relinking; no replacement exists in the active checkout."
        issues.append(f"- Broken CLI link `{link}` -> `{target}`. {fix}")
if issues:
    lines.extend(["## Broken brain commands and links", "Mention these to the owner before anything else:", *issues, ""])
# Read from the queue, not from a second reminder store. The list is sorted by due date.
try:
    reminders = subprocess.check_output(["bash", os.path.join(root_dir, "scripts/remind.sh"), "list", "--plain"], text=True).splitlines()
except (OSError, subprocess.CalledProcessError):
    reminders = []
# Local date: a reminder "on" a day is due from local midnight, not UTC midnight.
today = datetime.now().date().isoformat()
due = [row for row in reminders if row[:10] <= today]
if due:
    lines.extend(["## Reminders due", "Mention these to the owner before anything else:"])
    lines.extend(f"- {row}" for row in due)
    # Reminder titles stay stable for queue deduplication. Resolve live blockers
    # when rendering, so a closed session does not leave a stale PID in the note.
    if any(re.search(r"  Finish pi [0-9]+\.[0-9]+\.[0-9]+ tool update$", row) for row in due):
        try:
            blockers = subprocess.check_output(
                ["bash", os.path.join(root_dir, "scripts/tool-update.sh"), "pi", "blockers"],
                text=True, stderr=subprocess.DEVNULL, timeout=5,
            ).splitlines()
            if blockers and not blockers[0].startswith("No switched update"):
                lines.append("- Pi update blocked by: " + "; ".join(blockers) + ". Close these sessions before `brain tool-update pi finish` (do not force).")
            elif not blockers:
                lines.append("- No pre-switch Pi sessions remain; run `brain tool-update pi finish`.")
        except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
            pass  # The reminder stays visible even if runtime inspection fails.
    lines.append("")
# Findings an add-on marks for the session start: an open finding with a
# "startup" field goes before anything else, under that title, until the add-on
# clears it. The add-on owns the title; this script names no add-on.
alerts = {}
for fp in files:
    try:
        data = json.load(open(fp))
    except (OSError, json.JSONDecodeError):
        continue
    for f in data.get("findings", []) if isinstance(data, dict) else []:
        title = f.get("startup") if isinstance(f, dict) else None
        if isinstance(title, str) and title.strip() and f.get("status", "open") == "open":
            alerts.setdefault(" ".join(title.split())[:60], []).append(f)
for title, fs in alerts.items():
    lines.extend([f"## {title}", "Mention these to the owner before anything else:"])
    lines.extend(f"- {f.get('message', f.get('id'))} Fix: {f.get('suggested_action', '')}" for f in fs)
    lines.append("")
# Open git work: the few items worth a word at session start, so work a cut-off
# session left behind is seen by the next one, whatever agent that is.
try:
    ow = json.load(open(os.path.join(findings_dir, "check-open-work.json")))
    ow = [f for f in ow.get("findings", []) if f.get("status", "open") == "open" and f.get("severity") == "medium"]
except (OSError, json.JSONDecodeError):
    ow = []
if ow:
    ow.sort(key=lambda f: (":dirty-shared:" not in f.get("id", ""), -int(f.get("count") or f.get("age_days") or 0)))
    lines.extend(["## Open git work", "Work that never came back to its default branch. Mention it when you work in one of these repos:"])
    lines.extend(f"- {f.get('message', f.get('id'))}" for f in ow[:5])
    if len(ow) > 5:
        lines.append(f"- and {len(ow) - 5} more: run `still-needed --all`")
    lines.append("")
# Machines that stopped syncing: each one's sync-vault writes hosts/<host>/sync.json with
# the day it last synced. Older than two days means its notes and jobs drift from this
# one, and nothing else would show it.
import datetime
hosts_dir = os.path.join(os.path.realpath(os.environ.get('AGENTBRAIN_VAULT') or os.environ.get('VAULT_DIR') or os.path.join(root_dir, 'vault')), 'hosts')
stale = []
for hb in sorted(glob.glob(os.path.join(hosts_dir, '*', 'sync.json'))):
    try:
        day = datetime.date.fromisoformat(json.load(open(hb)).get('date', ''))
    except (OSError, ValueError, TypeError, AttributeError):
        continue
    age = (datetime.date.today() - day).days
    if age > 2:
        stale.append(f"- {os.path.basename(os.path.dirname(hb))}: last sync {day} ({age} days ago)")
if stale:
    lines.extend(["## Machines not syncing", "Mention these to the owner: run `bash scripts/sync/sync-vault.sh` on that machine, or check its backup job:"])
    lines.extend(stale)
    lines.append("")
# Devices without a CI: every device gets a CMDB check. The
# coverage check is advisory and per machine, so it stays out of the doctor and reports
# here: one line per tailnet device or ssh host that no note in any space describes.
try:
    cov = subprocess.run(
        ["bash", os.path.join(root_dir, "scripts/checks/check-cmdb-coverage.sh")],
        text=True, capture_output=True, timeout=20,
        env={k: v for k, v in os.environ.items() if k not in ("AGENTBRAIN_CONTEXT", "AGENTBRAIN_SPACE")},
    ).stdout.splitlines()
except (OSError, subprocess.TimeoutExpired):
    cov = []
new_devices = [l.strip().lstrip("· ").split(" has no CI")[0] for l in cov if " has no CI" in l]
if new_devices:
    lines.extend(["## Devices not in the CMDB",
        "Mention these to the owner: add a device note (`bash scripts/new-note.sh device vault/devices/<name>`), or list a device deliberately not tracked in vault/config/cmdb-ignore.txt:"])
    lines.extend(f"- {d}" for d in new_devices[:10])
    if len(new_devices) > 10:
        lines.append(f"- and {len(new_devices) - 10} more: run `bash scripts/checks/check-cmdb-coverage.sh`")
    lines.append("")
# An enabled add-on may add its own section: an executable bin/startup-section in
# its directory prints markdown (at most 12 lines, 10 s). The add-on owns what it
# says, including keeping untrusted text out of it; this script names no add-on.
vault_root = os.path.realpath(os.environ.get('AGENTBRAIN_VAULT') or os.environ.get('VAULT_DIR') or os.path.join(root_dir, 'vault'))
state_root = os.environ.get('ADDONS_STATE') or os.path.join(vault_root, 'addons')
for enabled in sorted(glob.glob(os.path.join(state_root, '*', 'enabled'))):
    addon = os.path.basename(os.path.dirname(enabled))
    for base in (state_root, os.path.join(root_dir, 'system', 'addons')):
        section = os.path.join(base, addon, 'bin', 'startup-section')
        if os.path.isfile(section) and os.access(section, os.X_OK):
            break
    else:
        continue
    try:
        out = subprocess.run([section], text=True, capture_output=True, timeout=10,
                             env={**os.environ, 'AGENTBRAIN_VAULT': vault_root}).stdout
    except (OSError, subprocess.TimeoutExpired):
        continue
    out = [l.rstrip() for l in out.splitlines()][:12]
    if any(l.strip() for l in out):
        lines.extend(out + [''])
lines.append(f"Generated: {generated}")
lines.append("")

if total_open == 0 and total_closed == 0:
    lines.append("No findings tracked yet — `vault/findings/` is empty.")
    lines.append("Run `bash scripts/capture-findings.sh <detector>` to populate.")
else:
    if total_open > 0:
        sev_summary = ", ".join(f"{c} {s}" for s, c in sorted(open_by_sev.items()))
        lines.append(f"**Open findings**: {total_open} ({sev_summary})")
        for det, n in sorted(open_by_det.items(), key=lambda x: -x[1]):
            lines.append(f"- {det}: {n}")
        lines.append("")
    if total_closed > 0:
        lines.append(f"**Auto-closed** (resolved since last run): {total_closed}")
        for det, n in sorted(auto_closed_by_det.items(), key=lambda x: -x[1]):
            lines.append(f"- {det}: {n}")
        lines.append("")
    lines.append("For details: call MCP tool `brain_findings_list(detector?, severity?, status?)`")
    lines.append("or read `vault/findings/<detector>.json` directly.")
    if total_open > 0:
        lines.append("Actionable triage list: `vault/backlog/auto-findings-triage.md` (regenerated each tick).")

content = "\n".join(lines) + "\n"
with open(tmp_file, "w") as f:
    f.write(content)

print(f"update-startup-context: {total_open} open, {total_closed} auto_closed across {len(files)} detector(s) → {os.path.relpath(out_file, root_dir)}")
PY

mv "$TMP_FILE" "$OUT_FILE"

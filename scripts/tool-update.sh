#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Side-by-side agent CLI updates. Never replace a running version's files at switch time.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
usage() { echo 'usage: brain tool-update <pi|claude|opencode|gemini> <guide|stage|check|switch|status|blockers|finish|prune|rollback|adopt|menu-state> [version|--force]' >&2; exit 2; }
[ "$#" -ge 1 ] || usage
tool="$1"; show_next=0
if [ "$#" -eq 1 ]; then action=status; show_next=1; shift
else action="$2"; shift 2; fi
[[ "$tool" =~ ^[a-z][a-z0-9-]*$ ]] || usage
profile="$ROOT/system/tool-profiles/$tool.json"
[ -f "$profile" ] || { echo "Unknown tool: $tool" >&2; exit 2; }
if [ "$tool" = claude ]; then NPM_PREFIX="$(npm prefix -g)"; export NPM_PREFIX; fi
# Profiles are committed data, never shell code. Python resolves only known placeholders.
field() { python3 - "$profile" "$1" <<'PY'
import json,os,sys
v=json.load(open(sys.argv[1]))
for key in sys.argv[2].split('.'):
    v=v[key]
if isinstance(v,list):
    print('\n'.join(v))
else:
    print(str(v).replace('${HOME}',os.environ['HOME']).replace('${NPM_PREFIX}',os.environ.get('NPM_PREFIX','')))
PY
}
field_opt() { python3 - "$profile" "$1" <<'PY'
import json,os,sys
v=json.load(open(sys.argv[1])).get(sys.argv[2],'')
print(str(v).replace('${HOME}',os.environ['HOME']))
PY
}
package="$(field package)"; manager="$(field manager)"; link="$(field symlink)"; entry="$(field entry)"; process="$(field process)"
home="${TOOL_VERSIONS_HOME:-$HOME/.local/share/tool-versions}"
base="$home/$tool"
# No untrusted tool/version may escape the staging root or become a manager flag.
version="${1:-}"
valid_version() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9.-]+)?$ ]]; }
active_file="$base/active" # version of switched staging directory (not a symlink)
active() { [ -f "$active_file" ] && IFS= read -r version < "$active_file" && valid_version "$version"; }
state() { printf '%s/state.json' "$base/$version"; }
get_state() { python3 - "$(state)" "$1" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))[sys.argv[2]])
PY
}
put_state() { python3 - "$(state)" "$1" "$2" <<'PY'
import json,sys
p=sys.argv[1]
try: d=json.load(open(p))
except FileNotFoundError: d={}
d[sys.argv[2]]=sys.argv[3]
with open(p+'.tmp','w') as f: json.dump(d,f)
import os
os.replace(p+'.tmp',p)
PY
}
# A reminder may already exist (e.g. from an interrupted finish). Never turn a
# completed CLI switch into a reported failure just because queue refuses duplicates.
remind_once() {
    local title="$1" due="$2"
    if AGENTBRAIN_DIR="$ROOT" bash "$ROOT/scripts/remind.sh" list --plain | awk -v t="$title" 'index($0, "  " t) > 0 { found=1 } END { exit !found }'; then
        return 0
    fi
    # The note's filename derives from the title, so a done reminder with the same
    # title still blocks it: titles carry the version, and a refusal only warns.
    AGENTBRAIN_DIR="$ROOT" bash "$ROOT/scripts/remind.sh" "$title" --on "$due" --scope "tool-update-$tool" >/dev/null \
        || echo "warning: could not set reminder '$title'" >&2
}
# Lifecycle of an update's reminders: switch opens "Finish <tool> <version> tool
# update"; finish settles it (done), rollback drops it (cancel); a finish that
# keeps the staged copy opens "Prune <tool> <version> tool update", settled by
# the prune that keeps nothing. $1 = title prefix, $2 = done|cancel.
settle_reminders() {
    [ "${TOOL_UPDATE_NO_REMIND:-0}" != 1 ] || return 0
    local id
    for id in $(AGENTBRAIN_DIR="$ROOT" bash "$ROOT/scripts/remind.sh" list --plain | awk -v t="  $1" 'index($0,t)>0 && / tool update$/ {print $2}'); do
        AGENTBRAIN_DIR="$ROOT" bash "$ROOT/scripts/remind.sh" "$2" "$id" >/dev/null
    done
}
# Replace the command symlink atomically without following the destination.
flip() {
    local target="$1" tmp
    [ -e "$target" ] || { echo "Missing target: $target" >&2; exit 1; }
    mkdir -p "$(dirname "$link")"
    tmp="${link}.tool-update.$$"
    ln -s "$target" "$tmp"
    if [ "$(uname -s)" = Darwin ]; then
        mv -fh "$tmp" "$link"
    else
        mv -fT "$tmp" "$link"
    fi
}
command_at() { if [ "$manager" = brew ]; then printf '%s/bin/%s' "$base/$version" "$tool"; else printf '%s/node_modules/%s/%s' "$base/$version" "$package" "$entry"; fi; }
# TOOL_UPDATE_LATEST stands in for the registry answer (tests, offline demos).
latest_pi() {
    if [ -n "${TOOL_UPDATE_LATEST:-}" ]; then printf '%s\n' "$TOOL_UPDATE_LATEST"; return; fi
    python3 - <<'PY'
import json, urllib.request
try:
    with urllib.request.urlopen('https://registry.npmjs.org/@earendil-works%2fpi-coding-agent/latest', timeout=3) as response:
        print(json.load(response)['version'])
except (OSError, ValueError, KeyError):
    pass  # Offline status remains usable.
PY
}
count_processes() {
    local stamp="$1" mode="${2:-counts}"
    # C locale: lstart is localized otherwise. A start time that cannot be read
    # counts as before the switch, so finish refuses rather than guessing.
    # Details show only PID/TTY/start time, not command arguments or session contents.
    LC_ALL=C ps -A -o pid= -o comm= | LC_ALL=C python3 -c 'import os,sys,subprocess,datetime
name,stamp,mode=sys.argv[1:]; before=after=0
for line in sys.stdin:
    parts=line.split(None,1)
    if len(parts)!=2 or os.path.basename(parts[1].strip())!=name: continue
    pid=parts[0]
    try:
        started=subprocess.check_output(["ps","-o","lstart=","-p",pid],text=True,stderr=subprocess.DEVNULL).strip()
        dt=datetime.datetime.strptime(started,"%a %b %d %H:%M:%S %Y").timestamp()
        old=dt < float(stamp)
    except ValueError:
        old=True
        started="unknown (treated as pre-switch)"
    except subprocess.CalledProcessError: continue
    if old:
        before+=1
        if mode=="details":
            try: tty=subprocess.check_output(["ps","-o","tty=","-p",pid],text=True,stderr=subprocess.DEVNULL).strip()
            except subprocess.CalledProcessError: tty="?"
            print(f"PID {pid} | terminal {tty or chr(63)} | started {started}")
    else: after+=1
if mode=="counts": print(f"before: {before}\nafter: {after}")' "$process" "$stamp" "$mode"
}
case "$action" in
blockers)
    active || { echo "No switched update for $tool"; exit 0; }
    count_processes "$(get_state switched_at)" details
    ;;
guide)
    # Pi has a registry lookup; other tools retain their explicit CLI workflow.
    if [ "$tool" != pi ]; then
        exec bash "$ROOT/scripts/tool-update.sh" "$tool"
    fi
    [ -r /dev/tty ] && [ -w /dev/tty ] || { echo 'Guide needs a terminal; use explicit stage/check/switch commands' >&2; exit 2; }
    # shellcheck source=scripts/installer/prompt-helper.sh
    . "$ROOT/scripts/installer/prompt-helper.sh"
    if active; then
        counts="$(count_processes "$(get_state switched_at)")"
        before="$(printf '%s\n' "$counts" | awk '/^before:/ {print $2}')"
        printf 'Pi %s is switched.\n%s\n' "$version" "$counts"
        if [ "$before" -gt 0 ]; then
            echo 'An older Pi session is still running. Close it before finishing; nothing was changed.'
            exit 0
        fi
        ab_prompt_confirm --default no "Finish Pi $version (update the global install)?" || exit 0
        exec bash "$ROOT/scripts/tool-update.sh" "$tool" finish
    fi
    latest="$(latest_pi)"
    [ -n "$latest" ] && valid_version "$latest" || { echo 'Could not determine the latest Pi version. Nothing was changed.' >&2; exit 1; }
    current="$("$link" --version 2>/dev/null || true)"
    echo "Pi installed: ${current:-unknown} | latest: $latest"
    case "$current" in
        *"$latest"*) echo 'Pi is already up to date.'; exit 0 ;;
    esac
    ab_prompt_confirm --default no "Stage and check Pi $latest, then switch new sessions to it?" || { echo 'No changes made.'; exit 0; }
    if [ ! -e "$base/$latest" ]; then
        bash "$ROOT/scripts/tool-update.sh" "$tool" stage "$latest"
    else
        echo "Pi $latest is already staged; checking it again."
    fi
    bash "$ROOT/scripts/tool-update.sh" "$tool" check "$latest"
    bash "$ROOT/scripts/tool-update.sh" "$tool" switch "$latest"
    echo 'Existing Pi sessions remain on their old version. Return to this menu to finish once they have closed.'
    ;;
stage)
    valid_version "$version" || { echo 'Invalid version' >&2; exit 2; }
    [ ! -e "$base/$version" ] || { echo 'Version already staged' >&2; exit 1; }
    mkdir -p "$base"
    dir="$base/$version"; mkdir "$dir"
    trap 'rm -rf "$dir"' ERR
    case "$manager" in
        npm) npm install --prefix "$dir" --no-save "$package@$version" ;;
        bun) bun add --cwd "$dir" "$package@$version" ;;
        brew)
            # --skip-link leaves the CLI link untouched; disable automatic keg cleanup.
            HOMEBREW_NO_INSTALL_CLEANUP=1 brew install --skip-link "$package"
            keg="$(brew --prefix "$package")"
            [ "$(basename "$keg")" = "$version" ] || { echo 'Brew did not install requested version' >&2; exit 1; }
            ln -s "$keg/bin" "$dir/bin" ;;
        *) echo 'Unsupported manager' >&2; exit 2 ;;
    esac
    bin="$(command_at)"; [ -f "$bin" ] || { echo 'Package entry missing' >&2; exit 1; }
    output="$("$bin" --version)"; [[ "$output" == *"$version"* ]] || { echo 'Installed version mismatch' >&2; exit 1; }
    put_state staged_version "$version"
    trap - ERR
    echo "Staged $tool $version"
    ;;
check)
    valid_version "$version" || usage
    bin="$(command_at)"; [ -f "$bin" ] || { echo 'Stage first' >&2; exit 1; }
    tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
    if [ "$tool" = pi ]; then
        mkdir -p "$tmp/agent/extensions"
        # Symlink extension sources, never credentials or the owner's agent directory.
        for ext in "$ROOT"/system/pi-config/extensions/*; do [ -f "$ext" ] && ln -s "$ext" "$tmp/agent/extensions/$(basename "$ext")"; done
        export PI_CODING_AGENT_DIR="$tmp/agent"
    fi
    while IFS= read -r flag; do [ -z "$flag" ] || "$bin" "$flag" >/dev/null; done < <(field checks)
    # Session compatibility, for a tool whose profile names an export flag and
    # its sessions directory: export a COPY of the newest session with the
    # running and the staged version and compare the entry counts.
    export_flag="$(field_opt session_export)"
    if [ -n "$export_flag" ]; then
        old="$(python3 - "$link" <<'PY'
import os,sys
print(os.path.realpath(sys.argv[1]))
PY
)"
        sessions="$(field_opt sessions)"
        if [ -d "$sessions" ]; then
            newest="$(python3 - "$sessions" <<'PY'
import pathlib,sys
files=pathlib.Path(sys.argv[1]).rglob('*.jsonl')
print(max(files,key=lambda p:p.stat().st_mtime,default=''))
PY
)"
            if [ -n "$newest" ]; then
                cp "$newest" "$tmp/session.jsonl"
                "$old" "$export_flag" "$tmp/session.jsonl" "$tmp/old.html" >/dev/null
                "$bin" "$export_flag" "$tmp/session.jsonl" "$tmp/new.html" >/dev/null
                python3 - "$tmp/old.html" "$tmp/new.html" <<'PY'
import sys,re,base64,json,html
# Pi's HTML export embeds the session as base64 JSON in #session-data (seen on
# 0.87.1 and 0.99.2); count its entries. A regex over the HTML found none.
def count(path):
    s=open(path,errors='replace').read()
    m=re.search(r'id="session-data"[^>]*>([^<]+)<',s)
    if not m: return 0
    raw=m.group(1).strip()
    try: d=json.loads(base64.b64decode(raw))
    except Exception: d=json.loads(html.unescape(raw))
    e=d.get('entries') or d.get('messages') if isinstance(d,dict) else d
    return len(e) if isinstance(e,list) else 0
a,b=map(count,sys.argv[1:]); print(f'Export entries: old={a} new={b}')
if not a or a!=b: sys.exit('Session export entry mismatch')
PY
            fi
        fi
    fi
    put_state checked_at "$(date +%s)"
    echo "Checks passed: $tool $version"
    ;;
switch)
    valid_version "$version" || usage
    [ ! -f "$active_file" ] || { echo 'Already switched; finish or rollback first' >&2; exit 1; }
    bin="$(command_at)"; [ -f "$bin" ] || { echo 'Stage first' >&2; exit 1; }
    get_state checked_at >/dev/null 2>&1 || { echo 'Run check before switch' >&2; exit 1; }
    [ -L "$link" ] || { echo 'Command is not a symlink' >&2; exit 1; }
    previous="$(readlink "$link")"
    # Save relative target as-is; resolved from the link directory for verification.
    case "$previous" in /*) old="$previous";; *) old="$(dirname "$link")/$previous";; esac
    [ -e "$old" ] || { echo 'Previous target missing' >&2; exit 1; }
    put_state previous_target "$previous"
    put_state switched_at "$(date +%s)"
    flip "$bin"
    printf '%s\n' "$version" > "$active_file"
    if [ "${TOOL_UPDATE_NO_REMIND:-0}" != 1 ]; then
        due="$(python3 -c 'import datetime;print((datetime.date.today()+datetime.timedelta(days=2)).isoformat())')"
        remind_once "Finish $tool $version tool update" "$due"
    fi
    echo "Switched $tool to $version"
    ;;
adopt)
    # Explicit version and previous-link file; does not flip, install, or schedule anything.
    valid_version "$version" || usage
    [ ! -f "$active_file" ] || { echo 'Already switched' >&2; exit 1; }
    previous_file="${2:-}"; [ -f "$previous_file" ] || { echo 'Provide previous-link file' >&2; exit 2; }
    bin="$(command_at)"; [ -f "$bin" ] && [ "$(python3 -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$link")" = "$(python3 -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$bin")" ] || { echo 'Current command does not point at staged entry' >&2; exit 1; }
    previous="$(<"$previous_file")"
    case "$previous" in /*) old="$previous";; *) old="$(dirname "$link")/$previous";; esac
    [ -e "$old" ] || { echo 'Previous target missing' >&2; exit 1; }
    put_state staged_version "$version"; put_state previous_target "$previous"; put_state switched_at "$(date +%s)"
    printf '%s\n' "$version" > "$active_file"
    echo "Adopted $tool $version (switch time approximated as adoption time)"
    ;;
menu-state)
    # key=value lines for the brain menu: phase (trial = switched, not finished),
    # current, previous (trial only), latest (Pi only, when the registry answers).
    semver() { "$1" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true; }
    if active; then
        previous="$(get_state previous_target)"
        case "$previous" in /*) old="$previous";; *) old="$(dirname "$link")/$previous";; esac
        printf 'phase=trial\ncurrent=%s\nprevious=%s\n' "$version" "$(semver "$old")"
    else
        printf 'phase=idle\ncurrent=%s\n' "$(semver "$link")"
    fi
    [ "$tool" != pi ] || printf 'latest=%s\n' "$(latest_pi)"
    ;;
status)
    if [ "$show_next" -eq 1 ] && [ "$tool" = pi ]; then
        available="$(latest_pi)"
        [ -z "$available" ] || echo "Latest available: pi $available"
    fi
    if active; then
        echo "switched: $tool $version"
        counts="$(count_processes "$(get_state switched_at)")"
        printf '%s\n' "$counts"
        if [ "$show_next" -eq 1 ]; then
            before="$(printf '%s\n' "$counts" | awk '/^before:/ {print $2}')"
            then_update=''
            [ -z "${available:-}" ] || [ "$available" = "$version" ] || then_update=", then update to $available"
            if [ "$before" -gt 0 ]; then
                echo "Next: close the $before session(s) still on the old version, then keep $version (brain tool-update $tool finish)$then_update"
            else
                echo "Next: keep $version (brain tool-update $tool finish)$then_update"
            fi
        fi
    else
        echo "not switched: $tool"
        if [ "$show_next" -eq 1 ]; then
            echo "Next: brain tool-update $tool stage ${available:-<version>}, check ${available:-<version>}, switch ${available:-<version>}"
        fi
    fi
    ;;
rollback)
    active || { echo 'Nothing switched' >&2; exit 1; }
    previous="$(get_state previous_target)"
    case "$previous" in /*) old="$previous";; *) old="$(dirname "$link")/$previous";; esac
    [ -e "$old" ] || { echo 'Previous target missing' >&2; exit 1; }
    flip "$old"; rm "$active_file"
    settle_reminders "Finish $tool $version " cancel
    echo "Rolled back $tool"
    ;;
finish)
    active || { echo 'Nothing switched' >&2; exit 1; }
    force=0; [ "${1:-}" != '--force' ] || force=1
    counts="$(count_processes "$(get_state switched_at)")"
    before="$(printf '%s\n' "$counts" | awk '/^before:/ {print $2}')"
    if [ "$before" -gt 0 ] && [ "$force" -ne 1 ]; then echo "Refusing: $before pre-switch processes remain. --force is the owner's call." >&2; exit 1; fi
    previous="$(get_state previous_target)"
    case "$previous" in /*) old="$previous";; *) old="$(dirname "$link")/$previous";; esac
    [ -e "$old" ] || { echo 'Previous global target missing' >&2; exit 1; }
    case "$manager" in
        npm)
            if [ "$tool" = gemini ]; then npm install --global --prefix "$(field global_prefix)" "$package@$version"
            else npm install --global "$package@$version"; fi ;;
        bun) bun add --global "$package@$version" ;;
        brew)
            HOMEBREW_NO_INSTALL_CLEANUP=1 brew install --skip-link "$package"
            old="$(brew --prefix "$package")/$entry" ;;
    esac
    # A manager may rewrite the command link; always atomically reset it to the global entry.
    [ -e "$old" ] || { echo 'Global entry missing after install' >&2; exit 1; }
    flip "$old"
    rm "$active_file"
    put_state finished_at "$(date +%s)"
    settle_reminders "Finish $tool $version " "done"
    echo "Finished $tool $version: the command now runs the global install"
    # Sessions started after the switch run from the staged directory. Removing
    # it under them is the very crash this command exists to prevent, so the
    # directory stays until they have ended (prune).
    after="$(printf '%s\n' "$counts" | awk '/^after:/ {print $2}')"
    if [ "${after:-0}" -gt 0 ]; then
        echo "Kept $base/$version: $after session(s) started after the switch still run from it. Run: brain tool-update $tool prune"
        if [ "${TOOL_UPDATE_NO_REMIND:-0}" != 1 ]; then
            due="$(python3 -c 'import datetime;print((datetime.date.today()+datetime.timedelta(days=2)).isoformat())')"
            remind_once "Prune $tool $version tool update" "$due"
        fi
    else
        rm -rf "${base:?}/${version:?}"
        echo "Removed $base/$version"
    fi
    ;;
prune)
    # Remove staged directories of finished updates once no process that
    # could run from them remains: every process started before the finish.
    active && { echo "An update is switched, not finished: run finish first" >&2; exit 1; }
    removed=0; kept=0
    for dir in "$base"/*/; do
        [ -f "$dir/state.json" ] || continue
        version="$(basename "$dir")"; valid_version "$version" || continue
        fin="$(get_state finished_at 2>/dev/null)" || continue
        before="$(count_processes "$fin" | awk '/^before:/ {print $2}')"
        if [ "$before" -gt 0 ]; then
            echo "Kept $tool $version: $before session(s) started before the finish may still run from it"; kept=$((kept+1))
        else
            rm -rf "${base:?}/${version:?}"; echo "Removed $base/$version"; removed=$((removed+1))
        fi
    done
    # Nothing kept: every version's prune reminder is settled.
    [ "$kept" -ne 0 ] || settle_reminders "Prune $tool " "done"
    [ "$removed" -gt 0 ] || [ "$kept" -gt 0 ] || echo "Nothing to prune for $tool"
    ;;
*) usage ;;
esac

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# brain-update.sh — self-update agentBrain to the latest release on your channel.
#
# The consumer half of the release-channel system (channel.sh is the picker).
# Resolves your channel to a git ref, fetches, and — only if there is something
# genuinely newer — fast-forwards behind a doctor --user gate, with an exact-ref
# rollback anchor. It never forces over uncommitted work or detaches you silently.
#
#   brain-update.sh            update to the newest release on your channel
#   brain-update.sh --check    report whether an update is available; change nothing
#   brain-update.sh --repo P   operate on repo P (default: AGENTBRAIN_DEV_DIR)
#   brain-update.sh --switch   allow switching branch / detaching to a tag
#
# Design notes:
#   - record the EXACT current ref (tag or SHA) up front; rollback uses that, not
#     "the previous tag" (edge sits on an untagged commit).
#   - a failed/offline fetch aborts cleanly: no half-pull, nothing changed.
#   - doctor --user gates EVERY channel, edge included; a broken HEAD is rejected.
set -euo pipefail
_BU_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck disable=SC1091
. "$_BU_DIR/installer/prompt-helper.sh"
# shellcheck source=lib/agent-dirs.sh
. "$_BU_DIR/lib/agent-dirs.sh"


# Default repo: resolve the ~/agentBrain alias (the switchable symlink `brain use`
# maintains) to the ACTIVE checkout, so updates land where the user actually is.
# Falls back to the conventional dev path when the alias is absent or not a repo.
# An explicit AGENTBRAIN_DEV_DIR (or --repo) always wins.
_default_repo() {
  local alias_path="${AGENTBRAIN_HOME:-$HOME}/agentBrain" target
  if [ -L "$alias_path" ]; then
    target="$(readlink "$alias_path" 2>/dev/null || true)"
    case "$target" in
      /*) : ;;                                        # absolute — keep
      ?*) target="$(dirname "$alias_path")/$target" ;; # relative — anchor at the alias dir
    esac
    if [ -n "$target" ] && [ -d "$target/.git" ]; then
      printf '%s\n' "$target"
      return
    fi
  elif [ -d "$alias_path/.git" ]; then
    # Consumer layout: ~/agentBrain is a real single checkout (no dev/live
    # symlink flip) — e.g. a Linux host installed straight from the release.
    printf '%s\n' "$alias_path"
    return
  fi
  printf '%s\n' "$HOME/Developer/agentBrain"   # the installer's default
}
REPO="${AGENTBRAIN_DEV_DIR:-$(_default_repo)}"
CHECK_ONLY=0
ALLOW_SWITCH=0
SESSION=0
DOCTOR_CMD="${BRAIN_UPDATE_DOCTOR:-}"   # env override (inherited by --session subprocess); --doctor-cmd wins

while [ $# -gt 0 ]; do
  case "$1" in
    --check)        CHECK_ONLY=1 ;;
    --switch)       ALLOW_SWITCH=1 ;;
    --session)      SESSION=1 ;;
    --repo)         REPO="$2"; shift ;;
    --doctor-cmd)   DOCTOR_CMD="$2"; shift ;;
    -h|--help)      sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "brain-update: unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

# --session: act on the configured auto_update mode, fail-safe. Called from the
# session-start flow, so it must NEVER abort a session — any error exits 0 quietly.
#   off    -> do nothing
#   notify -> report if an update is available, change nothing
#   ask    -> if an update is available, ASK before updating. Interactive shell
#             (TTY): y/N prompt. No TTY (agent session hook): print an agent-neutral
#             line so the consuming agent (any LLM/CLI) asks the user. (install default)
#   auto   -> update behind the gate; on any problem, just stay put
if [ "$SESSION" -eq 1 ]; then
  # Mark the whole session-start check (and its --check/full subprocesses) as
  # automated: the fetch below then uses a tighter budget and fails SILENTLY on an
  # unreachable/private origin, so a session start never hangs or shows a LAN URL.
  export BRAIN_UPDATE_SESSION=1
  CFG="${AGENTBRAIN_DIR:-$HOME/agentBrain}/vault/update/config.json"
  # auto_update default cascade (keep in sync with channel.sh, which seeds "ask"):
  #   config file missing  -> off  (never touch an unconfigured install)
  #   key missing in file  -> ask  (conservative: a config exists, so ask first)
  #   otherwise            -> the configured value
  m="$(python3 -c "import json,os;p='$CFG';print(json.load(open(p)).get('auto_update','ask') if os.path.exists(p) else 'off')" 2>/dev/null || echo off)"
  # Rate-limit: at most once per BRAIN_UPDATE_INTERVAL_H hours (default 12), so it
  # is cheap to call from every shell start / session hook. Stamp file per repo.
  stamp="${AGENTBRAIN_DIR:-$HOME/agentBrain}/vault/update/.last-session-check"
  interval_h="${BRAIN_UPDATE_INTERVAL_H:-12}"
  if [ "$m" != "off" ] && [ -f "$stamp" ]; then
    now=$(date +%s); last=$(cat "$stamp" 2>/dev/null || echo 0)
    if [ $(( (now - last) / 3600 )) -lt "$interval_h" ]; then exit 0; fi
  fi
  [ "$m" != "off" ] && { mkdir -p "$(dirname "$stamp")"; date +%s > "$stamp" 2>/dev/null || true; }
  case "$m" in
    off)    exit 0 ;;
    notify) bash "$0" --check ${REPO:+--repo "$REPO"} || true ;;          # show msg, never block
    ask)
      # Only prompt when there is genuinely an update. --check exits 10 when yes;
      # capture so set -e can't trip on the non-zero "update available" signal.
      rc=0; out="$(bash "$0" --check ${REPO:+--repo "$REPO"} 2>&1)" || rc=$?
      if [ "$rc" -eq 10 ]; then
        printf '%s\n' "$out"
        if [ -t 0 ] && [ -t 1 ]; then            # interactive shell: ask the human directly
          if ab_prompt_confirm --default no "Update agentBrain now?"; then bash "$0" ${REPO:+--repo "$REPO"} || true; fi
        else                                      # agent session hook: hand the decision to the agent
          printf '[agentBrain] An update is available. Ask the user whether to update; if yes, run: %s\n' "$REPO/scripts/brain-update.sh"
        fi
      fi
      ;;
    auto)
      # Update or stay put. Not fully silent: output goes to a log file so a
      # failed/rolled-back auto-update is inspectable afterwards.
      auto_log="${AGENTBRAIN_DIR:-$HOME/agentBrain}/vault/update/last-auto.log"
      mkdir -p "$(dirname "$auto_log")" 2>/dev/null || true
      bash "$0" ${REPO:+--repo "$REPO"} >"$auto_log" 2>&1 || true
      ;;
  esac
  exit 0   # a session-start check must never fail the session
fi

c() { printf '\033[%sm' "$1"; }
ok()   { printf '%s✓%s %s\n' "$(c '1;32')" "$(c 0)" "$*"; }
# Progress/diagnostics go to stderr — NOT stdout. The session-start hook injects
# this script's stdout into the agent context, so a "fetching <remote-url> …" line
# on stdout would surface a private/LAN origin URL in the session. Keep stdout for
# results only (ok/the check verdict); routes the remote URL away from the session.
info() { printf '%s·%s %s\n' "$(c 2)" "$(c 0)" "$*" >&2; }
warn() { printf '%s⚠%s %s\n' "$(c '1;33')" "$(c 0)" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "$(c '1;31')" "$(c 0)" "$*" >&2; exit 1; }

[ -d "$REPO/.git" ] || die "not a git repo: $REPO"
g() { git -C "$REPO" "$@"; }

CHANNEL_SH="$REPO/scripts/channel.sh"
[ -x "$CHANNEL_SH" ] || CHANNEL_SH="$(dirname "$0")/channel.sh"
# The update gate checks HEALTH, not personalization: an un-onboarded machine
# must still be able to take updates. check-onboarding reports 'pending' (exit 0)
# under this env instead of failing the gate.
export AGENTBRAIN_ONBOARDING_PENDING_OK=1
# --user: the install's health. A release carries no framework tests, so
# --fast, which runs them, could not pass on one and would roll back every update.
[ "${DOCTOR_CMD:-}" = "" ] && DOCTOR_CMD="bash $REPO/scripts/checks/doctor.sh --user"

# Read channel config — same path resolution as channel.sh (honours AGENTBRAIN_DIR).
CFG="${AGENTBRAIN_DIR:-$HOME/agentBrain}/vault/update/config.json"
cfg_val() {  # key default
  python3 -c "import json,os,sys
p='$CFG'
print(json.load(open(p)).get('$1','$2') if os.path.exists(p) else '$2')" 2>/dev/null || echo "$2"
}
chan="$(bash "$CHANNEL_SH" resolve 2>/dev/null || true)"   # resolved ref (branch or tag)
mode="$(cfg_val mode branch)"
remote="$(cfg_val source origin)"
channel_name="$(cfg_val channel prerelease)"

# What a channel resolves to is decided by the channel, not only by the mode.
# 'edge' is a branch by nature: it moves with every commit, so there is no tag
# for it to point at, in either mode. The mode governs how RELEASE channels
# (prerelease, stable) resolve. Deciding this once, here, keeps the two places
# below from drifting apart.
chan_is_branch=0
[ "$mode" = "branch" ] && chan_is_branch=1
[ "$channel_name" = "edge" ] && chan_is_branch=1
# Public next is always an RC tag, even if a maintainer chose branch mode.
[ "$channel_name" = "next" ] && chan_is_branch=0

# 0. Rollback anchor: ALWAYS the exact SHA. The branch name is not safe — a
#    fast-forward moves the branch pointer, so "reset to <branch>" after an ff
#    would land back on the broken commit. We keep cur_branch only
#    to know whether to land back on a branch or stay detached.
cur_branch="$(g rev-parse --abbrev-ref HEAD)"
cur_sha="$(g rev-parse HEAD)"
anchor="$cur_sha"

# 2. Fetch — failure aborts cleanly, nothing changed.
info "fetching $remote …"
# Hard time budget: an unreachable remote must never hang a session-start update
# check (git's own TCP timeout can take minutes; macOS has no timeout(1)). In a
# session-context check (BRAIN_UPDATE_SESSION=1) the budget is tighter and any
# failure is SILENT (exit 0, no message) — a private/unreachable origin must never
# surface a timeout or a LAN URL at session start.
_session="${BRAIN_UPDATE_SESSION:-0}"
_budget=16; [ "$_session" = 1 ] && _budget=8   # 8s manual · 4s automated session check
# The remote wins on tags: a same-named tag from the other lineage (LAN vs
# public) is overwritten, not refused in silence (see scripts/lib/lineage.sh).
g fetch --quiet --force --prune-tags --tags "$remote" 2>/dev/null &
_fpid=$!
_i=0
while [ "$_i" -lt "$_budget" ]; do
  kill -0 "$_fpid" 2>/dev/null || break
  sleep 0.5
  _i=$((_i + 1))
done
if kill -0 "$_fpid" 2>/dev/null; then
  kill "$_fpid" 2>/dev/null; wait "$_fpid" 2>/dev/null
  [ "$_session" = 1 ] && exit 0
  die "fetch from '$remote' timed out (unreachable?) — nothing changed"
fi
if ! wait "$_fpid"; then
  [ "$_session" = 1 ] && exit 0
  die "fetch from '$remote' failed (offline?) — nothing changed"
fi

# Resolve the channel AGAIN, now that the fetch brought new tags: the first
# resolution above ran on the tags that were already here, so a release cut
# since the last update would otherwise only be seen by the update after this one.
_chan2="$(bash "$CHANNEL_SH" resolve 2>/dev/null || true)"
[ -n "$_chan2" ] && chan="$_chan2"
[ -n "$chan" ] || die "channel resolved to nothing — no release on '$channel_name' yet (mode=$mode)"
# Resolve the target commit for the channel.
if [ "$chan_is_branch" -eq 1 ]; then
  target_ref="$remote/$chan"
  target="$(g rev-parse --verify "$target_ref" 2>/dev/null || true)"
else
  target_ref="$chan"
  target="$(g rev-parse --verify "refs/tags/$chan^{commit}" 2>/dev/null || true)"
fi
[ -n "$target" ] || die "cannot resolve target ref '$target_ref'"

short_t="$(g rev-parse --short "$target")"
short_h="$(g rev-parse --short HEAD)"

# 3. Compare by ancestry (robust; no version-string parsing).
if [ "$target" = "$cur_sha" ]; then
  desc="$(g describe --tags --match 'v*' 2>/dev/null || true)"
  ok "up to date — '$channel_name' is at $short_t${desc:+ ($desc)}, nothing changed"
  exit 0
fi
if g merge-base --is-ancestor "$target" HEAD 2>/dev/null; then
  # A stable tag behind an installed RC is a DOWNGRADE, not 'up to date' on
  # stable. Refuse the implicit switch, but allow a deliberate --switch and
  # let the doctor/rollback gate below check the older release before landing.
  if [ "$CHECK_ONLY" -eq 1 ]; then
    warn "channel '$channel_name' points to older release $short_t; use brain update --switch to return deliberately"
    exit 10
  fi
  if [ "$ALLOW_SWITCH" -eq 0 ]; then
    warn "channel '$channel_name' points to older release $short_t; nothing changed"
    info 're-run with --switch for an explicit downgrade behind the doctor/rollback gate'
    exit 11
  fi
fi

# There is something newer.
if [ "$CHECK_ONLY" -eq 1 ]; then
  ver="$(g show "$target:VERSION" 2>/dev/null | head -1 || echo '?')"
  warn "update available on '$channel_name': $short_h → $short_t  (VERSION $ver)"
  echo "  run: brain-update.sh"
  exit 10
fi

# 4. Pre-flight: never force over uncommitted work.
[ -z "$(g status --porcelain)" ] || die "working tree not clean — commit/stash first, then update"

# Fast-forward only. If we cannot ff (diverged, or not on the channel branch in
# branch-mode, or a tag in tag-mode), do not detach/force unless --switch.
ff_possible=0
if [ "$chan_is_branch" -eq 1 ] && [ "$cur_branch" = "$chan" ]; then
  g merge-base --is-ancestor HEAD "$target" 2>/dev/null && ff_possible=1
elif [ "$chan_is_branch" -eq 0 ] && [ "$cur_branch" != "HEAD" ]; then
  # Tag mode on a branch (the installer leaves a checkout on main): when the
  # release descends from HEAD, move the branch to it. Without this every stable
  # update would ask for --switch and leave the user detached.
  g merge-base --is-ancestor HEAD "$target" 2>/dev/null && ff_possible=1
fi

if [ "$ff_possible" -eq 1 ]; then
  info "fast-forward $cur_branch → $short_t"
  g merge --ff-only "$target" >/dev/null
else
  if [ "$ALLOW_SWITCH" -eq 0 ]; then
    warn "target $short_t ($target_ref) is newer, but a clean fast-forward isn't possible"
    info "you are on '$cur_branch'; channel '$channel_name' wants '$chan' ($mode mode)"
    info "re-run with --switch to check it out (detached for a tag)"
    exit 11
  fi
  info "switching to $target_ref ($short_t)"
  g checkout --quiet --detach "$target"
fi

# 5. Re-wire BEFORE the gate: the new code's checks may require the new
# wiring (e.g. a renamed skill whose links only exist after setup-skills).
# Idempotent + best-effort; on rollback the old code re-wires itself back.
rewire() {
  # One wiring primitive: `brain wire` (brain.sh). Best-effort here — wire's own
  # warnings carry the run-hints. A rollback can land on a checkout that predates
  # the CLI, so probe the help text and fall back to the direct scripts.
  if bash "$REPO/scripts/brain.sh" help 2>/dev/null | grep -q ' wire '; then
    bash "$REPO/scripts/brain.sh" wire --quiet </dev/null || true
    return 0
  fi
  if [ -f "$REPO/scripts/setup/setup-skills.sh" ]; then
    bash "$REPO/scripts/setup/setup-skills.sh" >/dev/null 2>&1 </dev/null || \
      warn "skill re-wire skipped/failed — run: bash $REPO/scripts/setup/setup-skills.sh"
  fi
  if [ -f "$REPO/scripts/configure-pi.sh" ] && { [ -d "$(pi_agent_dir)" ] || command -v pi >/dev/null 2>&1; }; then
    bash "$REPO/scripts/configure-pi.sh" >/dev/null 2>&1 </dev/null || \
      warn "Pi re-wire skipped/failed — run: bash $REPO/scripts/configure-pi.sh"
  fi
}
rewire

# 6. Doctor gate — applies to EVERY channel, edge included.
info "validating with doctor --user …"
doctor_log="$(mktemp "${TMPDIR:-/tmp}/brain-update-doctor.XXXXXX")"
if eval "$DOCTOR_CMD" >"$doctor_log" 2>&1; then
  rm -f "$doctor_log"
  new_ver="$(g show HEAD:VERSION 2>/dev/null | head -1 || echo '?')"
  ok "updated to $short_t on '$channel_name' (VERSION $new_ver)"
  info "rollback anchor was $anchor — discard with: git -C $REPO reset --hard $anchor"
  info "skills + Pi wired before the gate (self-healing wiring)"
else
  warn "doctor --user FAILED on $short_t — rolling back to ${anchor:0:9}"
  tail -5 "$doctor_log" >&2 || true
  info "full doctor log: $doctor_log"
  if [ "$ff_possible" -eq 1 ]; then
    # We fast-forwarded the channel branch (HEAD still on it); the branch moved
    # forward, so reset it back to the exact pre-update commit.
    g reset --hard --quiet "$anchor"
  elif [ "$cur_branch" != "HEAD" ]; then
    # We detached via --switch but started on a real branch. The branch itself
    # never moved (detach only moved HEAD), so check it back out to land where
    # we were — NOT a detached reset, which would strand us on the old SHA.
    g checkout --quiet "$cur_branch"
  else
    # We started detached; return to the exact pre-update commit.
    g checkout --quiet --detach "$anchor"
  fi
  rewire   # restore the OLD code's wiring so the machine stays consistent
  die "rolled back — '$channel_name' update rejected by the gate"
fi

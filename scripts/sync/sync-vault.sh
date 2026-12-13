#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Sync the private agentBrain vault repository to its configured remote.
# HTTP remotes use a token helper; SSH and local remotes do not need one.

set -euo pipefail

usage() {
	cat <<EOF
Usage: $0 [--dry-run] [commit-message]

Sync the private vault and nested sealed-space repositories.

Options:
  --dry-run   show pending vault/space changes without checking, committing, or pushing
  -h, --help  show this help and exit without side effects
EOF
}

DRY_RUN=0
case "${1:-}" in
	-h | --help)
		usage
		exit 0
		;;
	--dry-run)
		DRY_RUN=1
		shift
		;;
	--*)
		echo "sync-vault: unknown option: $1" >&2
		usage >&2
		exit 2
		;;
esac

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
# shellcheck source=scripts/lib/vault.sh
. "$ROOT_DIR/scripts/lib/vault.sh"
# shellcheck source=scripts/lib/git-token.sh
. "$ROOT_DIR/scripts/lib/git-token.sh"
LOCAL_DIR="$VAULT_DIR"
CHECK_SCRIPT="${AGENTBRAIN_LOCAL_CHECK_SCRIPT:-$ROOT_DIR/scripts/checks/check-vault-private.sh}"

# Pre-flight drift report (read-only): uncommitted work, merge debt and missing
# bumps, for the vault and known sibling repos. Report-only: it never blocks a
# sync, it makes drift visible before anything moves.
echo "==> Pre-flight change report"
bash "$ROOT_DIR/scripts/changes.sh" || true
echo ""
HELPER_PATH="${GITEA_HELPER_PATH:-$HOME/bin/gitea-helper.sh}"
REMOTE="${AGENTBRAIN_LOCAL_REMOTE:-origin}"
BRANCH="${AGENTBRAIN_LOCAL_BRANCH:-main}"
MESSAGE="${1:-Update private agentBrain vault notes}"

# This script pushes after it has taken the remote's commits; the vault's post-commit
# hook must not push the commit before that in the background.
export COMMIT_SKIP_PUSH=1
log() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }

# This machine's name for hosts/<host>/: its device CI when the CMDB knows it, else
# its hostname (lowercase, letters and digits). AGENTBRAIN_HOST overrides (tests).
host_id() {
	local h
	h="$(AGENTBRAIN_DIR="$ROOT_DIR" bash "$ROOT_DIR/system/skills/brain-cmdb/bin/brain-cmdb" here 2>/dev/null)" \
		|| h="$(printf '%s' "${AGENTBRAIN_HOST:-$(hostname -s 2>/dev/null || hostname)}" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9-')"
	printf '%s' "$h"
}

# hosts/<host>/sync.json: the day this machine last synced. Each machine writes only
# its own, so it never conflicts; the date changes once a day, so it adds at most one
# commit a day. It goes up with this sync's push, so a failing push shows as stale.
write_heartbeat() {
	local host file today
	host="$(host_id)"; [ -n "$host" ] || return 0
	file="$LOCAL_DIR/hosts/$host/sync.json"; today="$(date +%F)"
	grep -q "\"date\": \"$today\"" "$file" 2>/dev/null && return 0
	mkdir -p "$(dirname "$file")"
	printf '{\n  "host": "%s",\n  "date": "%s"\n}\n' "$host" "$today" > "$file"
}

# Take the other machines' commits before pushing: fetch, then put the local commits on
# top. Both sides changed the same file: abort, name the files, leave the repo as it was.
# For the vault and for every sealed space repo inside it.
pull_rebase() {  # [dir] [remote] [branch]
	local dir="${1:-.}" remote="${2:-$REMOTE}" branch="${3:-$BRANCH}" behind conflicts
	git_with_token "$GITEA_PRIVATE_TOKEN" -C "$dir" fetch --quiet "$remote" || { warn "$dir: fetch from $remote failed"; return 1; }
	git -C "$dir" rev-parse --verify -q "refs/remotes/$remote/$branch" >/dev/null || return 0
	behind="$(git -C "$dir" rev-list --count "HEAD..$remote/$branch")"
	[ "$behind" -eq 0 ] && return 0
	if git -C "$dir" rebase --quiet "$remote/$branch" >/dev/null 2>&1; then
		log "Took $behind commit(s) from $remote/$branch${1:+ into $(basename "$dir")}"
		return 0
	fi
	conflicts="$(git -C "$dir" diff --name-only --diff-filter=U | tr '\n' ' ')"
	git -C "$dir" rebase --abort 2>/dev/null || true
	warn "${1:+$(basename "$dir"): }this machine and $remote/$branch changed the same file(s): ${conflicts% }. Merge them by hand (git pull --rebase there), then sync again."
	return 1
}

# Fetch the Gitea token from the keychain helper and export it for the git
# pushes below. Sets an EXIT trap so the token is cleared even on early exit.
ensure_gitea_token() {
	# Only an http(s) remote needs a token; with ssh remotes (the vault and every
	# space) nothing is fetched and gitea-helper is not even loaded.
	local need=false d
	if remote_needs_token "$VAULT_DIR" "$REMOTE"; then need=true; fi
	for d in "$VAULT_DIR"/spaces/*/; do
		[ -e "$d/.git" ] || continue
		if remote_needs_token "$d" origin; then need=true; fi
	done
	if [ "$need" != true ]; then GITEA_PRIVATE_TOKEN=""; return 0; fi
	# shellcheck source=/dev/null
	source "$HELPER_PATH" >/dev/null 2>&1
	GITEA_PRIVATE_TOKEN="$(get_gitea_token)"
	export GITEA_PRIVATE_TOKEN
	trap 'unset GITEA_PRIVATE_TOKEN' EXIT
}

# Sync nested space repos. Owned spaces (spaces/<slug>/) are sealed out of the
# vault repo (.gitignore: spaces/) and each carry their OWN git repo + remote —
# so they must be committed and pushed independently. This walks every
# spaces/<slug>/ that has its own .git AND an 'origin' remote, auto-commits any
# pending changes (mirroring the vault flow), and pushes its current branch with
# the same Gitea token. A space without an origin is skipped, and a single space
# failure warns without aborting the rest. Reuses GITEA_PRIVATE_TOKEN from the
# caller — must run after that is exported.
sync_spaces() {
	local spaces_dir="$LOCAL_DIR/spaces" d name branch
	[[ -d "$spaces_dir" ]] || return 0
	for d in "$spaces_dir"/*/; do
		[[ -d "${d}.git" ]] || continue
		name="$(basename "$d")"
		if ! git -C "$d" remote get-url origin >/dev/null 2>&1; then
			warn "space $name: no 'origin' remote — skipped"
			continue
		fi
		log "Syncing space repo: $name"
		git -C "$d" add -A || { warn "space $name: git add failed"; continue; }
		if ! git -C "$d" diff --cached --quiet; then
			git -C "$d" commit -m "chore: sync $name space knowledge" \
				|| { warn "space $name: commit failed"; continue; }
		fi
		branch="$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null || echo master)"
		pull_rebase "$d" origin "$branch" || continue
		if git_with_token "$GITEA_PRIVATE_TOKEN" -C "$d" push origin "$branch"; then
			log "space $name pushed ($branch)"
		else
			warn "space $name: push failed"
		fi
	done
}

if [[ ! -d "$LOCAL_DIR/.git" ]]; then
	warn "No git repo found at $LOCAL_DIR"
	exit 1
fi

if [[ "$DRY_RUN" = "1" ]]; then
	log "Dry run: private local vault"
	git -C "$LOCAL_DIR" status --short
	if [[ -d "$LOCAL_DIR/spaces" ]]; then
		for _space in "$LOCAL_DIR"/spaces/*/; do
			[[ -d "${_space}.git" ]] || continue
			log "Dry run: space $(basename "$_space")"
			git -C "$_space" status --short
		done
	fi
	exit 0
fi

# Check the helper only when authentication is actually needed. A vault or
# nested space using SSH must work on a machine without an HTTP token helper.
needs_helper=false
if remote_needs_token "$LOCAL_DIR" "$REMOTE"; then needs_helper=true; fi
for _space in "$LOCAL_DIR"/spaces/*/; do
	[[ -e "${_space}.git" ]] || continue
	if remote_needs_token "$_space" origin; then needs_helper=true; fi
done
if [[ "$needs_helper" = true && ! -f "$HELPER_PATH" ]]; then
	warn "Gitea helper not found: $HELPER_PATH"
	exit 1
fi

log "Checking private vault repo"
cd "$LOCAL_DIR"

# Ensure the vault's commit gates are installed in THIS vault repo. Idempotent
# self-heal so re-clones / new machines get them without a manual step.
#
# Into the directory core.hooksPath names, when set: a hook dropped into
# .git/hooks is inert on a repo that points hooksPath elsewhere.
HOOK_DIR="$(git -C "$LOCAL_DIR" config core.hooksPath 2>/dev/null || true)"
HOOK_DIR="${HOOK_DIR:+$LOCAL_DIR/$HOOK_DIR}"; HOOK_DIR="${HOOK_DIR:-$LOCAL_DIR/.git/hooks}"
mkdir -p "$HOOK_DIR"
for hook in pre-commit post-commit; do
	HOOK_SRC="$ROOT_DIR/scripts/hooks/vault-$hook.sh"
	HOOK_DST="$HOOK_DIR/$hook"
	if [[ -f "$HOOK_SRC" ]] && ! cmp -s "$HOOK_SRC" "$HOOK_DST" 2>/dev/null; then
		install -m 0755 "$HOOK_SRC" "$HOOK_DST" 2>/dev/null && log "Installed vault $hook gate ($HOOK_DST)"
	fi
done

write_heartbeat
git status --short
if [[ -z "$(git status --porcelain)" ]]; then
	# Vault clean, but behind the remote is still possible, and a nested space repo
	# may still have its own changes.
	log "No vault changes to sync — checking space repos"
	ensure_gitea_token
	pull_rebase || exit 1
	# Clean is not the same as pushed: commits made by hand (or whose post-commit
	# push lost the race with another machine) are still only local.
	if [ "$(git rev-list --count "$REMOTE/$BRANCH..HEAD" 2>/dev/null || echo 0)" -gt 0 ]; then
		log "Pushing local commits to private Gitea remote: $REMOTE $BRANCH"
		git_with_token "$GITEA_PRIVATE_TOKEN" push "$REMOTE" "$BRANCH"
	fi
	sync_spaces || warn "one or more space repos failed to sync"
	unset GITEA_PRIVATE_TOKEN
	trap - EXIT
	exit 0
fi

if [[ -x "$CHECK_SCRIPT" ]]; then
	log "Running private local sanity check"
	"$CHECK_SCRIPT"
fi

# Inspect pending files BEFORE staging: a note declaring sealed-space ownership
# or an archive under personal exports must not enter the personal index.
if ! python3 "$ROOT_DIR/scripts/checks/check-vault-space-egress.py" --pending "$LOCAL_DIR"; then
	warn "space-egress gate failed — aborting before git add"
	exit 1
fi

log "Committing private local changes"
git add -A
if git diff --cached --quiet; then
	log "No staged changes after git add"
	exit 0
fi

# Recheck the actual index before commit (also enforced by the vault hook).
if ! python3 "$ROOT_DIR/scripts/checks/check-vault-space-egress.py" --staged "$LOCAL_DIR"; then
	warn "space-egress gate failed — aborting sync"
	exit 1
fi

# Agent-agnostic note-id gate (the pre-commit hook enforces the same on any
# commit path; running it here too covers a missing/bypassed hook). Abort the
# sync rather than commit a note with a mismatched uuid5 id.
if ! bash "$ROOT_DIR/scripts/hooks/validate-staged-note-ids.sh"; then
	warn "note-id gate failed — aborting sync. Fix the id(s) above and retry."
	exit 1
fi

git commit -m "$MESSAGE"

ensure_gitea_token
pull_rebase || exit 1
log "Pushing to private Gitea remote: $REMOTE $BRANCH"

git_with_token "$GITEA_PRIVATE_TOKEN" push "$REMOTE" "$BRANCH"

# Also sync nested owned-space repos to their own remotes (same token).
sync_spaces || warn "one or more space repos failed to sync"

unset GITEA_PRIVATE_TOKEN
trap - EXIT

log "Private local sync complete"

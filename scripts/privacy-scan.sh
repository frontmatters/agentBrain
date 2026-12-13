#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Privacy guardrail for agentBrain shared layer.
# Scans tracked files (or the staged diff with --staged) for personal identifiers,
# private infrastructure, and secret-like tokens that do not belong in GitHub.

set -euo pipefail

MODE="${1:-tracked}"
SCAN_DIR=""

# --git-identity <dir>: standalone guard for repos that get pushed publicly.
# Fails if any author/committer email in the whole history is not a noreply
# address. Catches a real personal/business email leaking into public git
# history — which the content scan (it skips .git) cannot see.
# Allowlist override: AGENTBRAIN_NOREPLY_PATTERN (default: matches "noreply").
if [ "$MODE" = "--git-identity" ]; then
	GIT_ID_DIR="${2:?usage: privacy-scan.sh --git-identity <repo>}"
	[ -d "$GIT_ID_DIR/.git" ] || { echo "Not a git repo: $GIT_ID_DIR" >&2; exit 2; }
	NOREPLY_PATTERN="${AGENTBRAIN_NOREPLY_PATTERN:-noreply}"
	bad="$(cd "$GIT_ID_DIR" && git log --format='%ae%n%ce' | sort -u \
		| { grep -ivE "$NOREPLY_PATTERN" || true; })"
	if [ -n "$bad" ]; then
		echo "Privacy scan failed: non-noreply email(s) in git history of $GIT_ID_DIR:" >&2
		printf '  %s\n' "$bad" >&2
		echo "Public repos must commit with a noreply identity (set GIT_COMMIT_EMAIL)." >&2
		exit 1
	fi
	echo "Git identity scan passed (all commits use a noreply email)."
	exit 0
fi

# Hard boundary: private extension files may live under vault/ only, never
# under public system/. Check the index (including staged files) before the
# content scan; matching content rules cannot detect a private filename.
if [[ "$MODE" == "tracked" || "$MODE" == "--tracked" || "$MODE" == "--staged" || "$MODE" == "staged" ]]; then
	private_paths=""
	while IFS= read -r -d '' path; do
		if [[ "$path" =~ (^|/)(\.private($|[./_-])|[^/]+\.private($|[./_-])) ]]; then
			private_paths+="${path}"$'\n'
		fi
	done < <(git ls-files --cached -z -- system/)
	if [[ -n "$private_paths" ]]; then
		echo "Privacy scan failed: .private file(s) in public system/ (move to vault/):" >&2
		printf '%s' "$private_paths" >&2
		exit 1
	fi
fi

# Public/generic rules only. Do not hardcode personal project names here.
# That rule was broken once, and the cost is worth spelling out: an employer
# name sat here among the generic financial and mail-domain rules. The
# script ships in every release and is readable on the public repo, so the
# guard published exactly the association it was added to hide. A reader needs
# no context to draw the conclusion from that company.
# Identifying terms (employers, customers, usernames, hostnames, project names)
# belong in the local denylist below, which is gitignored and never published.
# /Users/ requires a letter after the slash: a real macOS home path starts with
# a username, while API URL segments like api.github.com/users/$var (the scan
# is case-insensitive) interpolate a variable there and must not trip the scan.
PATTERN='(/Users/[A-Za-z]|/home/[^[:space:]]+|192\.168\.|10\.[0-9]+\.|172\.(1[6-9]|2[0-9]|3[01])\.|[A-Za-z0-9_-]\.local(:[0-9]+)?|@gmail|@icloud|@outlook|IBAN|gh[pousr]_[A-Za-z0-9_]{10,}|github_pat_[A-Za-z0-9_]+|sk-[A-Za-z0-9_-]{10,}|sk-ant|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|-----BEGIN .*PRIVATE KEY-----|eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+|xox[baprs]-[A-Za-z0-9-]{10,}|secret-value-here|real-token-here|your-password)'
LOCAL_DENYLIST="${AGENTBRAIN_PRIVACY_DENYLIST:-vault/security/privacy-denylist.txt}"

case "$MODE" in
--staged | staged)
	if git diff --cached --name-only --quiet; then
		exit 0
	fi
	hits=$(git grep --cached -n -I -i -E "$PATTERN" -- . ':(exclude)vault/**' || true)
	;;
tracked | --tracked)
	hits=$(git grep -n -I -i -E "$PATTERN" -- . ':(exclude)vault/**' || true)
	;;
--dir)
	SCAN_DIR="${2:?usage: privacy-scan.sh --dir <path>}"
	[ -d "$SCAN_DIR" ] || { echo "Not a directory: $SCAN_DIR" >&2; exit 2; }
	# Skip .git: VCS internals (e.g. the remote URL in .git/config) are not
	# published content and legitimately reference private infrastructure.
	hits=$(grep -rn -I -i -E --exclude-dir=.git "$PATTERN" "$SCAN_DIR" 2>/dev/null || true)
	;;
*)
	echo "Usage: $0 [tracked|--staged|--dir <path>]" >&2
	exit 2
	;;
esac

# Optional local denylist: put private project/customer/user names in
# vault/security/privacy-denylist.txt (gitignored), one grep -E pattern per line.
deny_hits=""
if [[ -f "$LOCAL_DENYLIST" ]]; then
	while IFS= read -r deny_pattern; do
		[[ -n "$deny_pattern" && ! "$deny_pattern" =~ ^[[:space:]]*# ]] || continue
		case "$MODE" in
		--staged | staged)
			extra_hits=$(git grep --cached -n -I -i -E "$deny_pattern" -- . ':(exclude)vault/**' || true)
			;;
		--dir)
			extra_hits=$(grep -rn -I -i -E --exclude-dir=.git "$deny_pattern" "$SCAN_DIR" 2>/dev/null || true)
			;;
		*)
			extra_hits=$(git grep -n -I -i -E "$deny_pattern" -- . ':(exclude)vault/**' || true)
			;;
		esac
		if [[ -n "$extra_hits" ]]; then
			# Kept separate from $hits on purpose. The generic pattern must not
			# match its own definition line, but a DENYLIST term appearing there
			# is the leak itself: that is how an employer name shipped publicly
			# for three weeks. Denylist hits skip the self-exemption below.
			deny_hits="${deny_hits}${deny_hits:+$'\n'}${extra_hits}"
		fi
	done <"$LOCAL_DENYLIST"
fi

# Allow known-safe generic documentation examples.
hits=$(printf '%s\n' "$hits" |
	grep -v '^$' |
	grep -vE '(^|/)LICENSE:' |
	grep -v '^\.gitignore:' |
	# Exempt the pattern DEFINITION only, not the whole file. Skipping the file
	# wholesale made privacy-scan.sh the one place in the repo where an
	# identifying term could sit unreported, and that is exactly where one sat:
	# an employer name lived in the public pattern for three weeks, shipped in
	# every release, while this line kept the scan green.
	grep -vE '^scripts/privacy-scan\.sh:[0-9]+:(PATTERN=|NOREPLY_PATTERN=)' |
	grep -v '^scripts/checks/check-vault-private\.sh:' |
	grep -v '^scripts/checks/check-agentbrain-shared\.sh:' |
	grep -v '^scripts/tests/shared-vault/test-check-shared\.sh:' |
	grep -v '^scripts/tests/shared-vault/test-sync-shared\.sh:' |
	grep -v 'proxy\.example' |
	grep -v '192\.0\.2\.1' |
	# A cdnjs library path carries a version (ten, three, one), which the 10.x
	# private-range rule reads as an address; a public CDN path is no leak.
	grep -vE 'cdnjs\.cloudflare\.com/ajax/libs/[A-Za-z0-9._-]+/[0-9][0-9.]*/' |
	grep -v '/home/linuxbrew' |
	grep -v '/home/demo' |
	grep -v 'localeCompare' |
	grep -v 'mymachine\.local' |
	grep -v 'system/Security-Guidance\.md' |
	# Minified third-party code vendored into an add-on (web/vendor/*.min.js|css):
	# its one long line matches the address rules by chance. The denylist below still applies.
	grep -vE '/web/vendor/[^/:]+\.min\.(js|css):' |
	grep -v '/bun\.lock:' ||
	true)

# Denylist hits join AFTER the exemptions: a private term is never a false
# positive, wherever it sits.
if [[ -n "$deny_hits" ]]; then
	hits="${hits}${hits:+$'\n'}${deny_hits}"
fi

if [[ -n "$hits" ]]; then
	echo "Privacy scan failed. Move personal/project/security context to vault/ or redact it:" >&2
	echo "$hits" >&2
	exit 1
fi

echo "Privacy scan passed."

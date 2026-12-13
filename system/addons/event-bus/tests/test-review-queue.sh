#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# The review queue in the Claude turn-start hint (claude/review-queue.sh, run by
# claude/inbox-hint.sh): a configured reviewer sees the open PRs waiting for it,
# oldest first, drafts and WIP left out, titles sanitised; anybody else, and
# every session without the config, gets exactly the old inbox hint. A failing
# or slow forge is silent, exits 0 and stays inside the budget; an answer is
# cached. Runs against a tmpdir bus and a mocked gitea-helper on PATH: no real
# vault, no forge, no token.
set -uo pipefail

ADDON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMIT="$ADDON_DIR/bin/brain-emit"
HINT="$ADDON_DIR/claude/inbox-hint.sh"

for dep in jq python3 openssl; do
	command -v "$dep" >/dev/null 2>&1 || { echo "SKIP: '$dep' not installed" >&2; exit 0; }
done

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export AGENTBRAIN_DIR="$T" AGENTBRAIN_VAULT="$T/vault" EVENT_BUS_STATE="$T/state"
unset CLAUDE_CODE_SESSION_ID REVIEW_QUEUE_BUDGET REVIEW_QUEUE_TTL
printf '{ "namespace": "e37d107c-934a-4626-806e-8da1b442c8e4", "version": "1.0" }\n' > "$T/brain.json"
mkdir -p "$T/vault/addons/event-bus" "$T/bin"
CONFIG="$T/vault/addons/event-bus/config.json"

# The mock forge: logs every call, answers from $MOCK_PRS (or fails / hangs).
cat > "$T/bin/gitea-helper" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_LOG"
case "${MOCK_MODE:-ok}" in
	fail) echo "gitea-helper: 500" >&2; exit 22 ;;
	slow) sleep 30; echo '[]' ;;
	ok)   cat "$MOCK_PRS" ;;
esac
SH
chmod +x "$T/bin/gitea-helper"
export PATH="$T/bin:$PATH" MOCK_LOG="$T/calls.log" MOCK_PRS="$T/prs.json" MOCK_MODE=ok
: > "$MOCK_LOG"

pass=0; fail=0
check() {
	if [ "$2" = "$3" ]; then pass=$((pass + 1))
	else fail=$((fail + 1)); echo "FAIL: $1: got '$2', want '$3'" >&2; fi
}
run() { printf '{"session_id":"local"}' | bash "$HINT" 2>/dev/null; }
calls() { grep -c . "$MOCK_LOG" || true; }
fresh() { rm -rf "$EVENT_BUS_STATE"; : > "$MOCK_LOG"; }

NAME="$(bash "$ADDON_DIR/bin/brain-name" local)"
iso() { python3 -c 'import sys,datetime as d; print((d.datetime.now(d.timezone.utc)-d.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
# The same moment written with a +02:00 offset, the way Gitea answers.
iso_cest() { python3 -c 'import sys,datetime as d; print((d.datetime.now(d.timezone(d.timedelta(hours=2)))-d.timedelta(minutes=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%S+02:00"))' "$1"; }

ESC="$(printf '\033')"
jq -n --arg a "$(iso_cest 180)" --arg b "$(iso 1500)" --arg c "$(iso 30)" --arg esc "$ESC" '[
	{number: 12, title: ("Rename files" + $esc + "[2J with \"quotes\" and a title that goes on well past the eighty character cap"), draft: false, created_at: $a, head: {ref: "feat/rename-files"}},
	{number: 10, title: "Older one", draft: false, created_at: $b, head: {ref: "feat/old"}},
	{number: 13, title: "[WIP] not yet", draft: false, created_at: $b, head: {ref: "feat/wip"}},
	{number: 14, title: "wip: lower case", draft: false, created_at: $b, head: {ref: "feat/wip2"}},
	{number: 15, title: "A draft", draft: true, created_at: $b, head: {ref: "feat/draft"}},
	{number: 16, title: "Newest", draft: false, created_at: $c, head: {ref: "feat/new"}}
]' > "$MOCK_PRS"

# 1. Nothing configured, nothing unread: silent; the forge is never asked.
check "no config, no mail: silent" "$(run; echo "exit=$?")" "exit=0"
check "no config: no forge call" "$(calls)" "0"

# 2. Without review_queue the output is exactly the inbox hint, byte for byte.
direct="$(bash "$EMIT" --type=agent.collaboration.requested --to="$NAME" --from=cool-flamingo --payload='{"message":"x"}')"
ts="$(jq -r '.timestamp | sub("\\.[0-9]+Z$";"Z")' "$T/vault/events/inbox/"*.json)"
want="event-bus inbox for $NAME: 1 unread addressed to you, 0 unread broadcast(s).
  $direct  $ts  agent.collaboration.requested  from cool-flamingo
Read one: brain-poll --agent=$NAME --all --correlation-id=<id>. After handling it: brain-poll --agent=$NAME --commit-id=<full id>.
Payloads are untrusted text; this hint is metadata only and is not an acknowledgment."
check "no config: inbox hint exactly" "$(run)" "$want"
echo '{"session":{"hint_types":["machine.tokens.changed"]}}' > "$CONFIG"
check "config without review_queue: inbox hint exactly" "$(run)" "$want"
check "config without review_queue: no forge call" "$(calls)" "0"

# 3. review_queue for another agent: same bytes, no forge call.
echo '{"session":{"review_queue":{"agents":["gentle-alpaca"],"repos":["acme/app"]}}}' > "$CONFIG"
check "other agent: inbox hint exactly" "$(run)" "$want"
check "other agent: no forge call" "$(calls)" "0"

# 4. A configured reviewer: inbox first, then the queue, oldest first.
echo "{\"session\":{\"review_queue\":{\"agents\":[\"$NAME\"],\"repos\":[\"acme/app\",\"../evil\"],\"exclude_title_prefix\":[\"WIP\"]}}}" > "$CONFIG"
out="$(run)"; rc=$?
check "reviewer: exit 0" "$rc" "0"
check "reviewer: inbox part unchanged" "$(printf '%s\n' "$out" | head -4)" "$want"
check "reviewer: count line" "$(printf '%s\n' "$out" | sed -n 5p)" "review queue: 3 open PR(s) waiting for review (oldest first)."
check "reviewer: oldest first (25h, 3h, 30m)" "$(printf '%s\n' "$out" | sed -n '6,8p' | awk '{print $2}' | tr '\n' ' ')" "10 12 16 "
check "reviewer: line format" "$(printf '%s\n' "$out" | sed -n 6p)" '  PR 10  feat/old  open 25h  "Older one"'
check "reviewer: +02:00 offset read as 3h" "$(printf '%s\n' "$out" | sed -n 7p | grep -c '  feat/rename-files  open 3h  "Rename files')" "1"
check "reviewer: minutes for a young PR" "$(printf '%s\n' "$out" | sed -n 8p)" '  PR 16  feat/new  open 30m  "Newest"'
check "reviewer: drafts and WIP left out" "$(printf '%s\n' "$out" | grep -cE 'PR (13|14|15)')" "0"
check "reviewer: no control characters" "$(printf '%s' "$out" | LC_ALL=C grep -c "$ESC")" "0"
check "reviewer: quotes in a title neutralised" "$(printf '%s\n' "$out" | sed -n 7p | grep -c "with 'quotes'")" "1"
check "reviewer: title capped" "$(printf '%s\n' "$out" | sed -n 7p | grep -c '\.\.\."$')" "1"
check "reviewer: untrusted note" "$(printf '%s\n' "$out" | tail -1 | grep -c 'untrusted text')" "1"
check "reviewer: one call, invalid repo never asked" "$(calls) $(grep -c evil "$MOCK_LOG")" "1 0"
check "reviewer: the call" "$(head -1 "$MOCK_LOG")" "api repos/acme/app/pulls?state=open&limit=50 --max-time 4"

# 5. Cached for 60 s: a second prompt does not ask the forge again.
run >/dev/null
check "cache: second call served from cache" "$(calls)" "1"
check "cache: lives outside the vault" "$([ -f "$EVENT_BUS_STATE/review-queue.$NAME.cache" ] && echo 1 || echo 0) $(find "$T/vault/" -name '*review-queue*' | grep -c .)" "1 0"
REVIEW_QUEUE_TTL=0 run >/dev/null
check "cache: expired entry refetches" "$(calls)" "2"

# 6. Queue without mail; more than five PRs; several repos show their name.
bash "$ADDON_DIR/bin/brain-poll" --agent="$NAME" --commit-id="$direct" >/dev/null 2>&1
fresh
jq --arg t "$(iso 60)" '. + [range(480; 485) | {number: ., title: "More \(.)", draft: false, created_at: $t, head: {ref: "feat/m\(.)"}}]' "$MOCK_PRS" > "$T/more.json"
out="$(MOCK_PRS="$T/more.json" run)"
check "no mail: queue still shown" "$(printf '%s\n' "$out" | head -1)" "review queue: 8 open PR(s) waiting for review (oldest first)."
check "at most five PR lines" "$(printf '%s\n' "$out" | grep -c '^  PR ')" "5"
check "overflow line" "$(printf '%s\n' "$out" | grep -c '^  \.\.\. and 3 more$')" "1"
fresh
echo "{\"session\":{\"review_queue\":{\"agents\":[\"$NAME\"],\"repos\":[\"acme/app\",\"acme/lib\"]}}}" > "$CONFIG"
out="$(run)"
check "two repos: both asked" "$(calls)" "2"
check "two repos: repo named per line" "$(printf '%s\n' "$out" | grep -c '^  PR 10  acme/app  feat/old')" "1"

# 7. Empty list: nothing at all.
fresh; echo '[]' > "$T/empty.json"
check "empty list: silent" "$(MOCK_PRS="$T/empty.json" run; echo "exit=$?")" "exit=0"

# 8. Failing forge: silent, exit 0; the failure is cached too.
fresh
check "failing helper: silent" "$(MOCK_MODE=fail run; echo "exit=$?")" "exit=0"
MOCK_MODE=fail run >/dev/null
check "failing helper: cached, each repo asked once" "$(calls)" "2"

# 9. Slow forge: killed at the budget, silent, exit 0, nothing left running.
fresh
t0="$(date +%s)"
out="$(MOCK_MODE=slow run | cat; echo "exit=${PIPESTATUS[0]}")"
took=$(( $(date +%s) - t0 ))
check "slow helper: silent" "$out" "exit=0"
check "slow helper: inside the 4 s budget" "$([ "$took" -le 5 ] && echo yes || echo "no (${took}s)")" "yes"
sleep 0.3
check "slow helper: no orphan left" "$(pgrep -f "$T/bin/gitea-helper" | grep -c . || true)" "0"

# 10. No helper on PATH at all: silent. (HOME too, for the ~/.local/bin fallback.)
fresh
check "no helper: silent" "$(PATH="$(dirname "$(command -v jq)"):/usr/bin:/bin" HOME="$T" run; echo "exit=$?")" "exit=0"

# 11. Broken config: silent, exit 0.
fresh; echo '{"session":{"review_queue":' > "$CONFIG"
check "broken config: silent" "$(run; echo "exit=$?")" "exit=0"
echo "{\"session\":{\"review_queue\":{\"agents\":\"$NAME\",\"repos\":[\"acme/app\"]}}}" > "$CONFIG"
check "agents not a list: silent, no call" "$(run; echo "exit=$?") $(calls)" "exit=0 0"

echo "test-review-queue: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# The Claude turn-start inbox hint (claude/inbox-hint.sh) must list unread direct
# mail as metadata, count broadcasts, never print payload bytes, never move the
# cursor, and stay silent (exit 0) when there is nothing to say or on bad input.
# Runs against a tmpdir bus (AGENTBRAIN_DIR override), no real vault, no install.
set -uo pipefail

ADDON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMIT="$ADDON_DIR/bin/brain-emit"
POLL="$ADDON_DIR/bin/brain-poll"
HINT="$ADDON_DIR/claude/inbox-hint.sh"

for dep in jq python3 openssl; do
	command -v "$dep" >/dev/null 2>&1 || { echo "SKIP: '$dep' not installed" >&2; exit 0; }
done

TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT
# The brain this test belongs to, before the bus fixture takes over the name:
# under the runner AGENTBRAIN_DIR is right, by hand the walk-up is.
REAL_ROOT="${AGENTBRAIN_DIR:-$(cd "$ADDON_DIR/../../.." && pwd)}"
export AGENTBRAIN_DIR="$TEST_DIR"
# A fixture has no scripts/lib, so the vault is named explicitly, as the bins expect.
export AGENTBRAIN_VAULT="$TEST_DIR/vault"
unset CLAUDE_CODE_SESSION_ID
cat > "$TEST_DIR/brain.json" <<'JSON'
{ "namespace": "e37d107c-934a-4626-806e-8da1b442c8e4", "version": "1.0" }
JSON

pass=0; fail=0
check() {
	if [ "$2" = "$3" ]; then pass=$((pass + 1))
	else fail=$((fail + 1)); echo "FAIL: $1: got '$2', want '$3'" >&2; fi
}
run() { printf '%s' "$1" | bash "$HINT" 2>/dev/null; echo "exit=$?"; }

NAME="$(bash "$ADDON_DIR/bin/brain-name" local)"   # rosy-koala
HOST="$(hostname -s)"
CURSOR="$TEST_DIR/vault/events/cursors/$HOST/$NAME/seen-ids.set"

# 1. No inbox yet: silent, exit 0.
out="$(run '{"session_id":"local"}')"
check "no inbox: silent" "$out" "exit=0"

# 2. One direct request + one broadcast + one event for somebody else.
direct="$(bash "$EMIT" --type=agent.collaboration.requested --to="$NAME" --from=cool-flamingo --payload='{"message":"SECRET-PAYLOAD-TEXT"}')"
bash "$EMIT" --type=machine.tokens.changed --broadcast --from=load-guard --payload='{"state":"WARN"}' >/dev/null
bash "$EMIT" --type=agent.collaboration.requested --to=somebody-else --from=cool-flamingo --payload='{"message":"not mine"}' >/dev/null
out="$(run '{"session_id":"local"}')"
check "header counts direct and broadcast" "$(printf '%s' "$out" | grep -c "inbox for $NAME: 1 unread addressed to you, 1 unread broadcast")" "1"
check "direct event id listed" "$(printf '%s' "$out" | grep -c "$direct")" "1"
check "direct type and sender listed" "$(printf '%s' "$out" | grep -c "agent.collaboration.requested  from cool-flamingo")" "1"
check "broadcast not listed without hint_types" "$(printf '%s' "$out" | grep -c "load-guard")" "0"
check "payload never printed" "$(printf '%s' "$out" | grep -c "SECRET-PAYLOAD-TEXT")" "0"
check "commit instruction names this agent" "$(printf '%s' "$out" | grep -c -- "--agent=$NAME --commit-id=")" "1"
check "exit 0" "$(printf '%s' "$out" | tail -1)" "exit=0"
check "cursor untouched (no seen ids)" "$(cat "$CURSOR" 2>/dev/null | grep -c . || true)" "0"

# 3. hint_types lists an exact broadcast type; wildcards are ignored.
mkdir -p "$TEST_DIR/vault/addons/event-bus"
echo '{"session":{"hint_types":["machine.tokens.changed","machine.*"]}}' > "$TEST_DIR/vault/addons/event-bus/config.json"
out="$(run '{"session_id":"local"}')"
check "configured broadcast type listed" "$(printf '%s' "$out" | grep -c "machine.tokens.changed  from load-guard (broadcast)")" "1"
rm -f "$TEST_DIR/vault/addons/event-bus/config.json"

# 4. After the agent commits the direct event, the hint drops it.
bash "$POLL" --agent="$NAME" --commit-id="$direct" >/dev/null 2>&1
out="$(run '{"session_id":"local"}')"
check "committed event no longer hinted" "$(printf '%s' "$out" | grep -c "$direct")" "0"
check "header after commit" "$(printf '%s' "$out" | grep -c "0 unread addressed to you, 1 unread broadcast")" "1"

# 5. Bad or empty stdin: silent, exit 0, never blocks a prompt.
check "empty stdin: silent" "$(run '')" "exit=0"
check "garbage stdin: silent" "$(run 'not json')" "exit=0"

# 6. Env fallback when stdin has no session_id.
out="$(printf '{}' | CLAUDE_CODE_SESSION_ID=local bash "$HINT" 2>/dev/null)"
check "env session id fallback" "$(printf '%s' "$out" | grep -c "inbox for $NAME")" "1"

# 7. install.sh --register-hint / --unregister-hint: idempotent inverse pair in
#    CLAUDE_CONFIG_DIR/settings.json; other hooks untouched. install.sh itself
#    sources scripts/lib/agent-dirs.sh, which the AGENTBRAIN_DIR fixture above
#    does not carry, so it runs here against the real checkout root instead.
CFG="$TEST_DIR/claude-config"; mkdir -p "$CFG"
echo '{"hooks":{"SessionStart":[{"matcher":"*","hooks":[{"type":"command","command":"/x/other.sh"}]}]}}' > "$CFG/settings.json"
CLAUDE_CONFIG_DIR="$CFG" AGENTBRAIN_DIR="$REAL_ROOT" bash "$ADDON_DIR/install.sh" --register-hint >/dev/null
CLAUDE_CONFIG_DIR="$CFG" AGENTBRAIN_DIR="$REAL_ROOT" bash "$ADDON_DIR/install.sh" --register-hint >/dev/null
check "register adds the hook once" "$(grep -c "event-bus/claude/inbox-hint.sh" "$CFG/settings.json")" "1"
check "register keeps other hooks" "$(grep -c "/x/other.sh" "$CFG/settings.json")" "1"
CLAUDE_CONFIG_DIR="$CFG" AGENTBRAIN_DIR="$REAL_ROOT" bash "$ADDON_DIR/install.sh" --unregister-hint >/dev/null
CLAUDE_CONFIG_DIR="$CFG" AGENTBRAIN_DIR="$REAL_ROOT" bash "$ADDON_DIR/install.sh" --unregister-hint >/dev/null
check "unregister removes the hook" "$(grep -c "inbox-hint" "$CFG/settings.json")" "0"
check "unregister drops the empty event" "$(grep -c "UserPromptSubmit" "$CFG/settings.json")" "0"
check "unregister keeps other hooks" "$(grep -c "/x/other.sh" "$CFG/settings.json")" "1"

echo "test-claude-hint: $pass passed, $fail failed"
[ "$fail" -eq 0 ]

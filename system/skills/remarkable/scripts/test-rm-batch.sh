#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test-rm-batch.sh — tests for rm-batch.sh against a fake rmapi that keeps its library
# as a tree file, so no tablet or cloud account is needed.
set -u

here="$(cd "$(dirname "$0")" && pwd)"
batch="$here/rm-batch.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
ok()  { echo "ok - $1"; pass=$((pass+1)); }
bad() { echo "NOT OK - $1"; fail=$((fail+1)); }

# --- fake rmapi: reads shell commands on stdin, edits $FAKE_TREE, records what it saw ---
cat > "$tmp/rmapi" <<'EOF'
#!/usr/bin/env bash
while IFS= read -r line; do
  echo "$line" >> "$FAKE_SEEN"
  case "$line" in
    "find /") cat "$FAKE_TREE" ;;
    mkdir*) p="${line#mkdir \"}"; p="${p%\"}"; echo "[d] $p" >> "$FAKE_TREE" ;;
    put*)   f="$(echo "$line" | cut -d'"' -f2)"; d="$(echo "$line" | cut -d'"' -f4)"
            n="$(basename "$f")"; echo "[f] $d/${n%.pdf}" >> "$FAKE_TREE" ;;
    rm*)    p="$(echo "$line" | cut -d'"' -f2)"; grep -vxF "[d] $p" "$FAKE_TREE" | grep -vxF "[f] $p" > "$FAKE_TREE.n"; mv "$FAKE_TREE.n" "$FAKE_TREE" ;;
    mv*)    s="$(echo "$line" | cut -d'"' -f2)"; d="$(echo "$line" | cut -d'"' -f4)"
            if [ -n "${FAKE_429:-}" ]; then echo "Error: failed to move entry request failed with status 429"; continue; fi
            if grep -qxF "[d] $d" "$FAKE_TREE"; then new="$d/$(basename "$s")"; else new="$d"; fi
            awk -v s="$s" -v n="$new" '{ t=substr($0,1,4); p=substr($0,5)
              if (p==s) p=n; else if (index(p, s"/")==1) p=n substr(p, length(s)+1)
              print t p }' "$FAKE_TREE" > "$FAKE_TREE.n"; mv "$FAKE_TREE.n" "$FAKE_TREE" ;;
  esac
done
EOF
chmod +x "$tmp/rmapi"
export RMAPI="$tmp/rmapi" FAKE_SEEN="$tmp/seen" FAKE_TREE="$tmp/tree"

reset_tree() {
  cat > "$FAKE_TREE" <<'EOF'
[d] /
[d] /Music
[f] /Music/Piano For Dummies
[f] /Notebook 12
[f] /Report | Q3 (draft)
[d] /Coding
[d] /Coding/working
[d] /Coding/working/JavaScript notes
[f] /Coding/working/javascript notes
[d] /Manuals
EOF
  : > "$FAKE_SEEN"
}

run() { (cd "$tmp" && "$batch" "$@" > "$tmp/out" 2>&1); echo $?; }

# --- happy path: mkdir, moves (one with | in the name), a rename, all in one session ---
reset_tree
cat > "$tmp/plan" <<'EOF'
# tidy up
mkdir "/notebooks"
mv "/Notebook 12" "/notebooks"
mv "/Report | Q3 (draft)" "/Music"
mv "/Music" "/music"
EOF
code="$(run run "$tmp/plan" --pause=0 --log="$tmp/log")"
[ "$code" = 0 ] && ok "valid batch runs (exit 0)" || bad "valid batch runs (exit $code: $(cat "$tmp/out"))"
grep -qxF "[f] /notebooks/Notebook 12" "$FAKE_TREE" && ok "file moved into the new folder" || bad "file moved into the new folder"
grep -qxF "[f] /music/Report | Q3 (draft)" "$FAKE_TREE" && ok "move and later rename both applied" || bad "move and later rename both applied"
[ "$(grep -cvE '^find /$' "$FAKE_SEEN")" = 4 ] && ok "comment and blank lines are not sent" || bad "comment and blank lines are not sent"
grep -q "files 4 -> 4" "$tmp/out" && ok "file count reported before and after" || bad "file count reported ($(cat "$tmp/out"))"
grep -q '^# files after: 4' "$tmp/log" && ok "log records the result" || bad "log records the result"

# --- check changes nothing ---
reset_tree
code="$(run check "$tmp/plan")"
[ "$code" = 0 ] && ! grep -q '^mv' "$FAKE_SEEN" && ok "check validates without sending changes" || bad "check validates without sending changes"

# --- refusals: nothing is sent when the plan is wrong ---
refuse() { # name, plan-line, expected message, [extra args]
  reset_tree; printf '%s\n' "$2" > "$tmp/bad"
  code="$(run run "$tmp/bad" --pause=0 --log="$tmp/log" ${4:-})"
  if [ "$code" = 1 ] && grep -q "$3" "$tmp/out" && ! grep -qE '^(mv|rm|mkdir|put)' "$FAKE_SEEN"; then ok "$1"; else bad "$1 (exit $code: $(cat "$tmp/out"))"; fi
}
refuse "unquoted arguments are refused" 'mv /Music /music' "not a valid command"
refuse "unknown command is refused" 'cp "/Music" "/x"' "not a valid command"
refuse "rm without --allow-rm is refused" 'rm "/Manuals"' "needs --allow-rm"
refuse "missing source is refused" 'mv "/Nope" "/music"' "source not in the tree"
refuse "case-only clash is refused" 'mv "/Coding/working/JavaScript notes" "/Coding/working/javascript notes"' "clashes with"
refuse "missing upload file is refused" 'put "/no/such.pdf" "/Inbox"' "file to upload not found"

# --- rm with --allow-rm runs ---
reset_tree; printf 'rm "/Manuals"\n' > "$tmp/rm"
code="$(run run "$tmp/rm" --pause=0 --allow-rm --log="$tmp/log")"
[ "$code" = 0 ] && ! grep -qxF "[d] /Manuals" "$FAKE_TREE" && ok "rm runs with --allow-rm" || bad "rm runs with --allow-rm ($(cat "$tmp/out"))"

# --- put counts as an expected new file ---
reset_tree; echo pdf > "$tmp/Paper.pdf"; printf 'put "%s" "/Music"\n' "$tmp/Paper.pdf" > "$tmp/put"
code="$(run run "$tmp/put" --pause=0 --log="$tmp/log")"
[ "$code" = 0 ] && grep -q "files 4 -> 5 (uploads in batch: 1)" "$tmp/out" && ok "an upload is an expected extra file" || bad "an upload is an expected extra file ($(cat "$tmp/out"))"

# --- a rate-limited session fails loudly ---
reset_tree; printf 'mv "/Notebook 12" "/Music"\n' > "$tmp/limited"
code="$(FAKE_429=1 run run "$tmp/limited" --pause=0 --log="$tmp/log")"
[ "$code" = 1 ] && grep -q "session reported errors" "$tmp/out" && ok "429 in the session output fails the run" || bad "429 in the session output fails the run ($(cat "$tmp/out"))"

# --- usage errors ---
code="$(run run "$tmp/plan" --pause=x)"; [ "$code" = 1 ] && ok "non-numeric pause is refused" || bad "non-numeric pause is refused"
code="$(run frobnicate)"; [ "$code" = 2 ] && ok "unknown subcommand prints usage (exit 2)" || bad "unknown subcommand prints usage (exit $code)"
code="$(run run "$tmp/missing")"; [ "$code" = 1 ] && ok "missing commands file is refused" || bad "missing commands file is refused"

echo "# $pass passed, $fail failed"
[ "$fail" -eq 0 ]

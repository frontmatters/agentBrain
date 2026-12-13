#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# test.sh — rename-note moves a note, re-derives its id and rewrites every link
# to it, or changes nothing at all.
#
# Runs against a throwaway vault: ids derive from the
# vault-relative path, not from where the vault lives, so the test never needs
# the user's own vault.
set -uo pipefail
export GIT_AUTHOR_NAME=agentbrain-test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=agentbrain-test GIT_COMMITTER_EMAIL=test@example.invalid

HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
ROOT="$(cd -P "$HERE/../../.." && pwd -P)"
RN="$HERE/bin/rename-note"
V="$(mktemp -d)"; export AGENTBRAIN_VAULT="$V"
# Agent config lives in a throwaway home too (scripts/lib/agent-dirs.sh).
export AGENTBRAIN_HOME="$V/../rn-home.$$"; unset CLAUDE_CONFIG_DIR PI_CONFIG_DIR
# shellcheck source=scripts/lib/agent-dirs.sh
. "$ROOT/scripts/lib/agent-dirs.sh"
mkdir -p "$(claude_config_dir)" && printf 'See ~/agentBrain/vault/learnings/Rn-Old-Note.md first.\n' > "$(claude_rules_file)"
fail=0
ok() { echo "  ok[$1]: $2"; }
bad() { echo "  FAIL[$1]: $2" >&2; fail=1; }
check() { if eval "$3"; then ok "$1" "$2"; else bad "$1" "$2"; fi; }
trap 'chmod -R u+w "$V" 2>/dev/null; rm -rf "$V" "$AGENTBRAIN_HOME"' EXIT

note() { # <vault-rel-path-no-ext> <body>
	mkdir -p "$(dirname "$V/$1.md")"
	printf -- '---\ndate: 2026-12-12\ntype: learning\ntags: [test]\nid: %s\n---\n%s\n' \
		"$(bash "$ROOT/scripts/uuid5-gen.sh" "vault/$1")" "$2" > "$V/$1.md"
}
git_seed() { git -C "$1" init -q -b main && git -C "$1" add -A && git -C "$1" -c commit.gpgsign=false commit -qm seed; }

# Long enough for git's rename detection (50% similarity), like a real note.
note learnings/Rn-Old-Note "the note that moves; top: [[Rn-Old-Note#top]]
$(for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "line $i of the body, which a rename does not change"; done)"
note learnings/rn-taken "already here"
note learnings/rn-unrelated-two "[[Rn-Old-Note-two]] and [[Rn-Old]] are other notes"
note learnings/rn-links "$(cat <<'EOF'
bare [[Rn-Old-Note]]
case [[rn-old-note|label]]
dash [[Rn‑Old‑Note#kop]]
embed ![[Rn-Old-Note]]
path [[learnings/Rn-Old-Note]]
ext [[Rn-Old-Note.md]]
| table | [[Rn-Old-Note\|cell]] |
inline `[[Rn-Old-Note]]` stays
```
[[Rn-Old-Note]] in a fence stays
```
EOF
)"
note notes/rn-dup "one"
note other/Rn-Dup "two"
note "notes/Rn Mixed Case" "a name to normalise"
note notes/README "a convention name"
note notes/_rn-meta "an underscore convention"
note notes/rn-run-2026-10-24T10-52 "a timestamped name"
note notes/rn-plan.wargame "a dotted suffix"
note archive/Rn-Archived "archived, not offered"
note learnings/Rn-Case-Only "only the case changes"
note learnings/rn-case-link "see [[Rn-Case-Only]]"
note notes/rn-folder/index "a folder index"
git_seed "$V"; echo "spaces/*" >> "$V/.git/info/exclude"   # as the real vault's .gitignore does
mkdir -p "$V/spaces/sp-rntest"
note spaces/sp-rntest/notes/rn-space-link "from a sealed space: [[Rn-Old-Note]]"
git_seed "$V/spaces/sp-rntest"

links="$V/learnings/rn-links.md"
# shellcheck disable=SC2034  # before, new and out are read by the eval'd check strings
before="$(cat "$links")"

# --- dry run changes nothing ---------------------------------------------------
"$RN" learnings/Rn-Old-Note "Rn New Note" --dry-run > "$V/../rn-dry.$$" 2>&1
check dry-run "nothing moved, nothing rewritten" '[ -f "$V/learnings/Rn-Old-Note.md" ] && [ ! -e "$V/learnings/rn-new-note.md" ] && [ "$(cat "$links")" = "$before" ]'
check dry-run-plan "the plan names the normalised target and the link count" 'grep -q "learnings/rn-new-note.md" "$V/../rn-dry.$$" && grep -q "links: 9" "$V/../rn-dry.$$"'
check dry-run-agent-files "a path to the note in an agent's instruction file is reported" 'grep -qF "$(claude_rules_file):1" "$V/../rn-dry.$$"'
rm -f "$V/../rn-dry.$$"

# --- refusals --------------------------------------------------------------------
check refuse-taken "an existing target is refused" '! "$RN" learnings/Rn-Old-Note rn-taken >/dev/null 2>&1 && [ -f "$V/learnings/Rn-Old-Note.md" ]'
check refuse-name-taken "a target name that exists in another folder is refused" '! "$RN" learnings/Rn-Old-Note other/rn-taken >/dev/null 2>&1 && [ ! -e "$V/other/rn-taken.md" ]'
check refuse-ambiguous "an old name two notes share is refused" '! "$RN" notes/rn-dup rn-dup-new >/dev/null 2>&1 && [ -f "$V/notes/rn-dup.md" ]'
check refuse-repo "a move into a sealed space is refused" '! "$RN" learnings/Rn-Old-Note spaces/sp-rntest/notes/moved >/dev/null 2>&1 && [ -f "$V/learnings/Rn-Old-Note.md" ]'
check refuse-index "an index.md is refused; the folder names it" '! "$RN" notes/rn-folder/index rn-folder-new >/dev/null 2>&1 && [ -f "$V/notes/rn-folder/index.md" ] && [ ! -e "$V/notes/rn-folder-new.md" ]'

# --- a write that fails half-way rolls everything back -------------------------------
# Files are written in sorted order: learnings/rn-links.md is rewritten first, the
# read-only note in spaces/ fails after it, so the restore has real work to undo.
chmod a-w "$V/spaces/sp-rntest/notes/rn-space-link.md"
"$RN" learnings/Rn-Old-Note "Rn New Note" >/dev/null 2>&1 && bad rollback "rename succeeded over a read-only linking note"
check rollback "the note is back and no link was left rewritten" '[ -f "$V/learnings/Rn-Old-Note.md" ] && [ ! -e "$V/learnings/rn-new-note.md" ] && [ "$(cat "$links")" = "$before" ] && [ -z "$(git -C "$V" status --porcelain)" ]'
chmod u+w "$V/spaces/sp-rntest/notes/rn-space-link.md"

# --- the rename --------------------------------------------------------------------
printf 'unrelated\n' > "$V/rn-staged-elsewhere.txt"; git -C "$V" add rn-staged-elsewhere.txt
"$RN" learnings/Rn-Old-Note "Rn New Note" --commit > "$V/../rn-out.$$" 2>&1 || { bad runs "rename-note exited non-zero"; sed 's/^/      /' "$V/../rn-out.$$" >&2; }
# shellcheck disable=SC2034
new="$V/learnings/rn-new-note.md"
check moved "moved to the normalised name" '[ -f "$new" ] && [ ! -e "$V/learnings/Rn-Old-Note.md" ]'
check self "a link to itself follows" 'grep -qF "[[rn-new-note#top]]" "$new"'
check id "the id follows the new path" 'grep -q "^id: $(bash "$ROOT/scripts/uuid5-gen.sh" vault/learnings/rn-new-note)$" "$new"'
check bare "bare link" 'grep -qx "bare \[\[rn-new-note\]\]" "$links"'
check alias "a case variant keeps its label" 'grep -qx "case \[\[rn-new-note|label\]\]" "$links"'
check dash "a link with non-breaking hyphens keeps its anchor" 'grep -qx "dash \[\[rn-new-note#kop\]\]" "$links"'
check embed "an embed stays an embed" 'grep -qx "embed !\[\[rn-new-note\]\]" "$links"'
check path "a path-style link gets the new path" 'grep -qx "path \[\[learnings/rn-new-note\]\]" "$links"'
check ext "a link with .md keeps it" 'grep -qx "ext \[\[rn-new-note.md\]\]" "$links"'
check table "a table-escaped label keeps its escape" 'grep -qF "| table | [[rn-new-note\|cell]] |" "$links"'
check code "links in inline code and fences stay as written" 'grep -qF "inline \`[[Rn-Old-Note]]\` stays" "$links" && grep -qx "\[\[Rn-Old-Note\]\] in a fence stays" "$links"'
check others "a longer or shorter name is another note" 'grep -qF "[[Rn-Old-Note-two]] and [[Rn-Old]]" "$V/learnings/rn-unrelated-two.md"'
check space "a link inside a sealed space follows" 'grep -qF "[[rn-new-note]]" "$V/spaces/sp-rntest/notes/rn-space-link.md"'
check commit-vault "the vault commits the rename and nothing else" '[ -z "$(git -C "$V" status --porcelain -- learnings)" ] && git -C "$V" diff --cached --name-only | grep -qx rn-staged-elsewhere.txt'
check commit-space "the space commits its own link change" '[ -z "$(git -C "$V/spaces/sp-rntest" status --porcelain)" ] && [ -n "$(git -C "$V/spaces/sp-rntest" log --oneline --grep="rn-new-note")" ]'
check history "git sees a rename, not a delete and an add" 'git -C "$V" log -1 --name-status -M | grep -q "^R.*learnings/Rn-Old-Note.md.*learnings/rn-new-note.md"'
rm -f "$V/../rn-out.$$"

# --- a rename that changes only the case (one file on a case-insensitive disk) ----------
"$RN" learnings/Rn-Case-Only rn-case-only >/dev/null 2>&1 || bad case-only "a case-only rename was refused"
check case-only "a case-only rename moves the file and its links" '[ "$(cd "$V/learnings" && ls | grep -ix rn-case-only.md)" = rn-case-only.md ] && grep -qF "[[rn-case-only]]" "$V/learnings/rn-case-link.md" && grep -q "^id: $(bash "$ROOT/scripts/uuid5-gen.sh" vault/learnings/rn-case-only)$" "$V/learnings/rn-case-only.md"'

# --- edge cases: each in a fresh vault -------------------------------------------
fresh() { # a small committed vault of its own, so these cases do not disturb the ones above
	W="$(mktemp -d)"; export AGENTBRAIN_VAULT="$W"
	note2() { mkdir -p "$(dirname "$W/$1.md")"; printf -- '---\ndate: 2026-12-12\ntype: learning\ntags: [test]\nid: %s\n---\n%s\n' "$(bash "$ROOT/scripts/uuid5-gen.sh" "vault/$1")" "$2" > "$W/$1.md"; }
	note2 learnings/rv-target "$(for i in 1 2 3 4 5 6 7 8; do echo "body line $i"; done)"
	note2 learnings/rv-link "see [[rv-target]]"
	git_seed "$W"
}
fresh; note2 learnings/rv-dead "a link to [[rv-not-written-yet]] and nothing else"; git -C "$W" add -A; git -C "$W" commit -qm dead
check rv-dead-inside "a dead link inside the moved note does not block it" '"$RN" learnings/rv-dead rv-dead-moved >/dev/null 2>&1 && [ -f "$W/learnings/rv-dead-moved.md" ]'
rm -rf "$W"

fresh; note2 learnings/rv-untracked "never committed"
check rv-untracked-commit "--commit works for a note git never tracked" '"$RN" learnings/rv-untracked rv-untracked-moved --commit >/dev/null 2>&1 && [ -f "$W/learnings/rv-untracked-moved.md" ] && [ -z "$(git -C "$W" status --porcelain -- learnings/rv-untracked-moved.md)" ]'
rm -rf "$W"

fresh; printf 'see [[rv-target]]\r\nand more\r\n' > "$W/learnings/rv-crlf.md"; git -C "$W" add -A; git -C "$W" commit -qm crlf
chmod a-w "$W/learnings/rv-link.md"   # sorted after rv-crlf.md: the restore has a CRLF file to put back
"$RN" learnings/rv-target rv-moved >/dev/null 2>&1
check rv-crlf-restore "a restore puts CRLF line ends back byte for byte" '[ -z "$(git -C "$W" status --porcelain)" ]'
chmod u+w "$W/learnings/rv-link.md"
check rv-crlf-keep "a rewrite keeps CRLF line ends" '"$RN" learnings/rv-target rv-moved >/dev/null 2>&1 && [ "$(grep -c $'"'"'\r$'"'"' "$W/learnings/rv-crlf.md")" = 2 ]'
rm -rf "$W"

fresh; printf 'staged edit\n' >> "$W/learnings/rv-target.md"; git -C "$W" add learnings/rv-target.md
chmod a-w "$W/learnings/rv-link.md"
"$RN" learnings/rv-target rv-moved >/dev/null 2>&1
check rv-index-restore "a restore keeps a staged edit staged" 'git -C "$W" diff --cached -- learnings/rv-target.md | grep -q "staged edit"'
chmod u+w "$W/learnings/rv-link.md"; rm -rf "$W"

fresh; mkdir -p "$W/../rv-outside.$$"
check rv-escape "a new name with .. is refused" '! "$RN" learnings/rv-target ../rv-outside.$$/x >/dev/null 2>&1 && ! "$RN" learnings/rv-target learnings/../x >/dev/null 2>&1 && [ -f "$W/learnings/rv-target.md" ] && [ ! -e "$W/../rv-outside.$$/x.md" ]'
check rv-absolute "an absolute new path is refused, not a traceback" 'out2="$("$RN" learnings/rv-target /tmp/x 2>&1)"; [ $? -ne 0 ] && ! printf "%s" "$out2" | grep -q Traceback'
rm -rf "$W" "$W/../rv-outside.$$"

fresh; printf -- '---\ndate: 2026-12-12\ntype: learning\ntags: [test]\nid:\n---\n```yaml\nid: keep-me\n```\n' > "$W/learnings/rv-noid.md"; git -C "$W" add -A; git -C "$W" commit -qm noid
"$RN" learnings/rv-noid rv-noid-moved >/dev/null 2>&1
check rv-id-frontmatter "only the frontmatter id is touched" 'grep -qx "id: keep-me" "$W/learnings/rv-noid-moved.md" || grep -qx "id: keep-me" "$W/learnings/rv-noid.md"'
rm -rf "$W"

fresh; printf 'my own unsaved line\n' >> "$W/learnings/rv-link.md"
check rv-dirty-commit "--commit refuses when a file it would change has edits of its own" '! "$RN" learnings/rv-target rv-moved --commit >/dev/null 2>&1 && [ -f "$W/learnings/rv-target.md" ] && grep -q "my own unsaved line" "$W/learnings/rv-link.md"'
rm -rf "$W"

fresh; printf 'an unclosed [[ bracket\nthen [[rv-target]] on the next line\n' > "$W/learnings/rv-unclosed.md"; git -C "$W" add -A; git -C "$W" commit -qm unclosed
check rv-per-line "a link after an unclosed [[ on an earlier line is still found" '"$RN" learnings/rv-target rv-moved >/dev/null 2>&1 && grep -qF "then [[rv-moved]]" "$W/learnings/rv-unclosed.md"'
rm -rf "$W"

fresh
check rv-dir-case "a folder typed in another case lands in the real folder, id and links follow it" '"$RN" learnings/rv-target Learnings/rv-moved >/dev/null 2>&1 && [ -f "$W/learnings/rv-moved.md" ] && grep -q "^id: $(bash "$ROOT/scripts/uuid5-gen.sh" vault/learnings/rv-moved)$" "$W/learnings/rv-moved.md"'
rm -rf "$W"
export AGENTBRAIN_VAULT="$V"

# --- normalise -----------------------------------------------------------------------
# shellcheck disable=SC2034
out="$("$RN" --normalize 2>&1)"
check normalize-report "names that are not lowercase kebab-case are listed with a proposal" 'printf "%s" "$out" | grep -q "notes/Rn Mixed Case.md -> notes/rn-mixed-case.md"'
check normalize-quiet "a normalised name is not listed" '! printf "%s" "$out" | grep -q "rn-new-note"'
check normalize-conventions "convention names, timestamps, dots and archives are not offered" '! printf "%s" "$out" | grep -qE "README|_rn-meta|T10-52|wargame|Rn-Archived"'
"$RN" --normalize notes --apply >/dev/null 2>&1
check normalize-apply "apply renames through the same checked path" '[ -f "$V/notes/rn-mixed-case.md" ] && [ ! -e "$V/notes/Rn Mixed Case.md" ] && grep -q "^id: $(bash "$ROOT/scripts/uuid5-gen.sh" vault/notes/rn-mixed-case)$" "$V/notes/rn-mixed-case.md"'

if [ "$fail" -eq 0 ]; then echo "PASS rename-note"; else echo "FAIL rename-note" >&2; exit 1; fi

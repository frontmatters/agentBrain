#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# rm-batch.sh — run a batch of reMarkable library changes safely through rmapi.
#
# Why: every separate `rmapi` call logs in and loads the whole tree, and the reMarkable
# cloud answers a burst of them with HTTP 429. One rmapi session with a pause between
# commands gets through; this script does exactly that, checks the plan against the
# current tree first, and compares the file count before and after.
#
# Usage:
#   rm-batch.sh tree                    print the full tree (rmapi `find /`)
#   rm-batch.sh check <commands-file>   preflight only, changes nothing
#   rm-batch.sh run   <commands-file> [--pause=5] [--allow-rm] [--log=FILE]
#
# Commands file: one command per line, every argument in double quotes; blank lines and
# lines starting with # are skipped.
#   mkdir "/Projects"
#   mv "/Notebook 12" "/notebooks"            move into a folder
#   mv "/Music" "/music"                      rename (target does not exist yet)
#   put "/path/on/mac/file.pdf" "/Inbox"      upload
#   rm "/Manuals"                             only with --allow-rm
#
# Preflight (check and run) refuses the batch when:
#   - a line is not one of the forms above
#   - an rm appears without --allow-rm
#   - an mv source does not exist in the tree, or a put file does not exist on disk
#   - an mv rename would clash with another entry whose name differs only in case
#     (rmapi matches names case-insensitively: "JavaScript notes" and "javascript
#     notes" in one folder cannot both be addressed)
# Names that contain "/" cannot be addressed by rmapi at all; rename those on the tablet.
#
# Env: RMAPI   rmapi binary (default: rmapi on PATH)
# Exit: 0 done, 1 preflight refused or run failed, 2 usage
# Bash 3.2 compatible.
set -u

RMAPI="${RMAPI:-rmapi}"
DEFAULT_PAUSE=5

die() { echo "rm-batch: $*" >&2; exit 1; }
usage() { sed -n '10,13p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

tree() {
  echo 'find /' | "$RMAPI" 2>&1 | grep -E '^\[[df]\] /'
}

# Parse one line into CMD, A1, A2. Returns 1 for a line that is not a valid command.
parse() {
  CMD=""; A1=""; A2=""
  local re2='^(mv|put)[[:space:]]+"([^"]+)"[[:space:]]+"([^"]+)"[[:space:]]*$'
  local re1='^(mkdir|rm)[[:space:]]+"([^"]+)"[[:space:]]*$'
  if [[ "$1" =~ $re2 ]]; then CMD="${BASH_REMATCH[1]}"; A1="${BASH_REMATCH[2]}"; A2="${BASH_REMATCH[3]}"; return 0; fi
  if [[ "$1" =~ $re1 ]]; then CMD="${BASH_REMATCH[1]}"; A1="${BASH_REMATCH[2]}"; return 0; fi
  return 1
}

# preflight <commands-file> <tree-file> <allow-rm 0|1>; prints problems, returns 1 if any.
preflight() {
  local file="$1" treefile="$2" allow_rm="$3" n=0 problems=0 line
  # Paths created earlier in the batch count as existing for later lines.
  local created; created="$(mktemp)"
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n+1))
    case "$line" in ''|\#*) continue ;; esac
    if ! parse "$line"; then echo "line $n: not a valid command (quote every argument): $line"; problems=$((problems+1)); continue; fi
    case "$CMD" in
      rm)
        [ "$allow_rm" = 1 ] || { echo "line $n: rm needs --allow-rm (never delete without the owner's yes): $A1"; problems=$((problems+1)); } ;;
      mkdir)
        echo "$A1" >> "$created" ;;
      put)
        [ -f "$A1" ] || { echo "line $n: file to upload not found: $A1"; problems=$((problems+1)); } ;;
      mv)
        if ! grep -qxF "[d] $A1" "$treefile" && ! grep -qxF "[f] $A1" "$treefile" && ! grep -qxF "$A1" "$created"; then
          echo "line $n: source not in the tree: $A1"; problems=$((problems+1)); continue
        fi
        # A rename: target is not an existing folder. Check case-only clashes in its parent.
        if ! grep -qxF "[d] $A2" "$treefile" && ! grep -qxF "$A2" "$created"; then
          local parent="${A2%/*}" name="${A2##*/}"
          local want; want="$(lower "$parent/$name")"
          local clash
          clash="$(sed -n 's/^\[[df]\] //p' "$treefile" | while IFS= read -r p; do
            [ "$p" = "$A1" ] && continue
            [ "${p%/*}" = "$parent" ] || continue
            if [ "$(lower "$p")" = "$want" ]; then echo "$p"; fi
          done | head -1)"
          if [ -n "$clash" ]; then echo "line $n: \"$A2\" clashes with \"$clash\" (rmapi ignores case)"; problems=$((problems+1)); fi
          echo "$A2" >> "$created"
        fi ;;
    esac
  done < "$file"
  rm -f "$created"
  [ "$problems" -eq 0 ]
}

count_files() { grep -c '^\[f\] /' "$1" | tr -d ' '; }

cmd="${1:-}"; shift || true
case "$cmd" in
  tree) tree; exit $? ;;
  check|run) ;;
  *) usage ;;
esac

file="${1:-}"; [ -n "$file" ] || usage; shift
[ -f "$file" ] || die "no such commands file: $file"
pause="$DEFAULT_PAUSE"; allow_rm=0; log=""
for arg in "$@"; do
  case "$arg" in
    --pause=*) pause="${arg#--pause=}" ;;
    --allow-rm) allow_rm=1 ;;
    --log=*) log="${arg#--log=}" ;;
    *) usage ;;
  esac
done
case "$pause" in ''|*[!0-9]*) die "--pause must be whole seconds" ;; esac

before="$(mktemp)"; trap 'rm -f "$before" "${after:-}"' EXIT
tree > "$before"
[ -s "$before" ] || die "could not read the tree (is rmapi linked? run \`rmapi\` once)"

if ! preflight "$file" "$before" "$allow_rm"; then
  echo "rm-batch: refused; nothing was changed" >&2
  exit 1
fi
if [ "$cmd" = check ]; then echo "rm-batch: plan is valid ($(count_files "$before") files in the library)"; exit 0; fi

[ -n "$log" ] || log="rm-batch-$(date +%Y%m%d-%H%M%S).log"
{
  echo "# rm-batch $(date '+%Y-%m-%d %H:%M:%S') file=$file pause=${pause}s"
  echo "# files before: $(count_files "$before")"
  echo "# commands:"; grep -vE '^[[:space:]]*(#|$)' "$file" | sed 's/^/#   /'
} > "$log"

# One session: commands in order with a pause between them (the cloud rate-limits bursts).
grep -vE '^[[:space:]]*(#|$)' "$file" | while IFS= read -r line; do
  echo "$line"; sleep "$pause"
done | "$RMAPI" >> "$log" 2>&1

after="$(mktemp)"; tree > "$after"
nb="$(count_files "$before")"; na="$(count_files "$after")"
added="$(grep -cE '^[[:space:]]*put ' "$file" | tr -d ' ')"
errors="$(grep -ciE 'error|status 429' "$log" | tr -d ' ')"
{ echo "# files after: $na"; echo "# errors in session output: $errors"; } >> "$log"

echo "rm-batch: files $nb -> $na (uploads in batch: $added), errors: $errors, log: $log"
expected=$((nb + added))
if [ "$allow_rm" = 0 ] && [ "$na" -ne "$expected" ]; then
  echo "rm-batch: file count changed unexpectedly; compare with \`rm-batch.sh tree\` and the log" >&2
  exit 1
fi
[ "$errors" -eq 0 ] || { echo "rm-batch: the session reported errors; rerun \`check\` on the remaining lines" >&2; exit 1; }
exit 0

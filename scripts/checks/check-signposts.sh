#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# check-signposts.sh — public text never says what a cleanup removed.
#
# A changelog line such as "the example no longer carries a real address" tells
# every reader that an older version did, and which one. Removing material and
# then announcing the removal sends people to the history to find it. Public
# text (commit messages, changelogs, release notes, deprecation messages) names
# what changed in neutral terms: "Documentation edits.", "Repackaged.",
# "Superseded; use X or later." The reason belongs in the private vault.
#
# It looks for the signature of such a sentence, not for sensitive words: an
# artefact that "no longer contains" material named as belonging to someone,
# a version that "carried" it, something removed "from public", material that
# "moved to the private vault", history "cleaned of private data". Product
# sentences ("strips IPs from logs", "no longer asks for your username") do not
# match. It is a backstop for the common forms, not proof: at commit time it
# warns, doctor (`--tree`, the changelogs) blocks, and the release review reads
# every changed line.
#
# Usage:
#   check-signposts.sh --message <file>   a commit message or any text file
#   check-signposts.sh --staged           lines the staged changes add to changelogs and release notes
#   check-signposts.sh --tree             every tracked changelog and release note
# Exit: 0 clean, 1 a signpost found, 2 usage error.
set -uo pipefail

MODE=""; TARGET=""
for a in "$@"; do
	case "$a" in
		--message) MODE="message" ;;
		--staged)  MODE="staged" ;;
		--tree)    MODE="tree" ;;
		-h|--help) sed -n '3,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
		-*) echo "check-signposts: unknown option: $a" >&2; exit 2 ;;
		*)  TARGET="$a" ;;
	esac
done
[ -n "$MODE" ] || { echo "check-signposts: need --message <file>, --staged or --tree" >&2; exit 2; }

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"

# scan <label>: reads text on stdin, prints "<label>:<line>: <text>" per hit.
scan() {
	python3 -c '
import re, sys
# Material named as belonging to someone. Plain product words (username, hostname, IPs,
# "the private vault") are not in it: they describe features, not a past leak.
material = (r"(personal (path|name|address|account|username|data)|real (address|repository|e-?mail|host)"
            r"|owner[- ]?(specific|name|path|material|tools?)|private (name|path|host|address)"
            r"|client[- ](name|project|application|specifics)|internal host|maintainer.s own"
            r"|build path|build machine|publishing machine|real project)")
W = r"[^;:,.()]"  # no clause break between the parts of one form
forms = [
    # the artefact no longer has it: "the README no longer contains a real address"
    r"\bno longer (carries|carry|contains?|includes?|names?|mentions?|ships?|exposes?|lists?|shows?|has|holds?)\b" + W + r"{0,40}?" + material,
    # it had it: "this version carried a build path of the publishing machine"
    r"\b(carried|contained|included|shipped|exposed|leaked)\b" + W + r"{0,60}?" + material,
    # taken out of something public: "dropped client-project references from public skills"
    r"\b(remove[sd]?|drop(s|ped)?|strip(s|ped)?|scrub(s|bed)?|purge[sd]?|redact(s|ed)?|clean(s|ed)?)\b[^;.]{0,60}?(" + material + r"|\b(references|names|paths|mentions)\b)[^;.]{0,40}?\bfrom (the )?public\b",
    # where private material went, at the end of a clause
    r"\b(moved|went|relocated) (in)?to (the |a )?private (vault|repository|space)\s*([.;,)]|$)",
    r"\bcleaned of (private|personal) data\b",
    # owner-specific names removed: "remove owner-specific names"
    r"\b(remove[sd]?|drop(s|ped)?|strip(s|ped)?)\s+(the |all |any )?owner[- ]specific\b",
]
pat = re.compile("|".join("(?:" + f + ")" for f in forms), re.I)
label = sys.argv[1]
# A wrapped list item or paragraph continues on indented lines; join them so a
# sentence split over two lines is read as one. Each entry keeps its first line number.
entries = []
for n, line in enumerate(sys.stdin, 1):
    if label == "commit message" and line.lstrip().startswith("#"):
        continue
    if entries and line[:1] in (" ", "\t") and line.strip():
        entries[-1][1] += " " + line.strip()
    else:
        entries.append([n, line.strip()])
for n, text in entries:
    if pat.search(text):
        print(f"{label}:{n}: {text[:160]}")
' "$1"
}

hits=""
case "$MODE" in
	message)
		[ -f "$TARGET" ] || { echo "check-signposts: no such file: $TARGET" >&2; exit 2; }
		hits="$(scan "commit message" < "$TARGET")"
		;;
	staged)
		diff="$(git -C "$ROOT_DIR" diff --cached -U0 --no-color -- '*CHANGELOG*.md' '*release-notes*' '*RELEASE*.md')" || { echo "check-signposts: git diff failed; not measured" >&2; exit 2; }
		hits="$(printf "%s\n" "$diff" | grep '^+[^+]' | sed 's/^+//' | scan "staged")"
		;;
	tree)
		files="$(git -C "$ROOT_DIR" ls-files -- "*CHANGELOG*.md" "*release-notes*" "*RELEASE*.md")" || { echo "check-signposts: git ls-files failed; not measured" >&2; exit 2; }
		while IFS= read -r f; do
			[ -n "$f" ] || continue
			h="$(scan "$f" < "$ROOT_DIR/$f")"
			[ -n "$h" ] && hits="${hits}${hits:+
}$h"
		done <<< "$files"
		;;
esac

if [ -n "$hits" ]; then
	echo "check-signposts: public text points at what a cleanup removed:" >&2
	printf '  %s\n' "$hits" >&2
	echo "  -> say what changed in neutral terms (\"Documentation edits.\", \"Repackaged.\"); keep the reason in the vault" >&2
	exit 1
fi
exit 0

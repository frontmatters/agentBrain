#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# vault-pre-commit.sh — the vault's pre-commit gate, versioned SOURCE.
#
# Installed into every vault by scripts/sync/sync-vault.sh (idempotent
# self-heal, into whatever directory core.hooksPath names). This is the one
# copy, so every vault gets the same layers at commit time.
#
# pre-commit (vault/ repo): every commit to the vault should pass the same
# content rules that doctor.sh enforces.
#
# Layers:
#   1. validate-note-id.sh on each staged .md (cheap, per-file)
#   2. check-vault-private.sh: plaintext-secret scan over the working tree.
#      This vault is private, so private URLs and project names are allowed; the
#      scan blocks high-confidence credential patterns only. Doctor alone would
#      catch it after the fact, and a pushed secret stays in the history.
#   3. check-nda.sh --staged: owner material outside its space
#   4. check-intake.sh --staged: invisible characters carried in from outside
#   5. check-vault-space-egress.py --staged: explicit space metadata and archives
#   The full check-vault-content.sh (wikilinks too) scans the entire tree and
#   would slow every commit, so it stays in doctor.
#
# Skip-escape: COMMIT_SKIP_VALIDATE=1 git commit … (use sparingly)

set -euo pipefail

if [[ "${COMMIT_SKIP_VALIDATE:-0}" = "1" ]]; then
  echo "pre-commit (vault/): COMMIT_SKIP_VALIDATE=1 — skipping note validation" >&2
  exit 0
fi

# Resolve agentBrain root (where validate-note-id.sh lives).
BRAIN_DIR="${BRAIN_DIR:-$(realpath ~/agentBrain 2>/dev/null \
                       || (cd ~/agentBrain 2>/dev/null && pwd -P))}"
VALIDATOR="$BRAIN_DIR/scripts/validate-note-id.sh"
# This hook is installed as a copy inside the vault, so the library cannot sit
# beside it: it is found through BRAIN_DIR, and the vault is asked for BY that
# root. Left to itself the library answers for the checkout its own file lives
# in, which is another brain whenever BRAIN_DIR/scripts is a link.
if [ -f "$BRAIN_DIR/scripts/lib/vault.sh" ]; then
  # shellcheck source=scripts/lib/vault.sh
  . "$BRAIN_DIR/scripts/lib/vault.sh"
  VAULT_DIR="$(vault_dir "$BRAIN_DIR")"
else
  echo "pre-commit (vault/): scripts/lib/vault.sh not found under $BRAIN_DIR — skipping" >&2
  exit 0
fi

if [ ! -x "$VALIDATOR" ]; then
  echo "pre-commit (vault): validate-note-id.sh not found at $VALIDATOR — skipping" >&2
  exit 0
fi

# Collect staged .md files (NUL-safe).
staged=()
while IFS= read -r -d '' path; do
  [[ "$path" == *.md ]] && staged+=("$path")
done < <(git diff --cached --name-only -z --diff-filter=ACMR)

# An archive can be staged without any Markdown. Check it before the early exit.
EGRESS_CHECK="$BRAIN_DIR/scripts/checks/check-vault-space-egress.py"
if [ ! -f "$EGRESS_CHECK" ] || ! python3 "$EGRESS_CHECK" --staged "$VAULT_DIR"; then
  echo "✗ pre-commit (vault/) BLOCKED: space-egress check failed." >&2
  exit 1
fi

if [[ ${#staged[@]} -eq 0 ]]; then
  exit 0
fi

# Validate each. The repo root is the vault (VAULT_DIR).
fail=0
for rel_local in "${staged[@]}"; do
  abs="$VAULT_DIR/$rel_local"
  if [ -f "$abs" ]; then
    if ! "$VALIDATOR" "$abs"; then
      fail=1
    fi
  fi
done

if [ "$fail" -ne 0 ]; then
  echo "" >&2
  echo "✗ pre-commit (vault/) BLOCKED: at least one staged file failed UUID5 validation." >&2
  echo "  Fix: regenerate id via 'bash \$BRAIN_DIR/scripts/uuid5-gen.sh vault/<path-no-ext>'" >&2
  echo "  Bypass (use sparingly): COMMIT_SKIP_VALIDATE=1 git commit …" >&2
  exit 1
fi

# run_layer <label> <header> <indent> <cmd...>: run one layer's check with its
# output in a private temp file, and on failure print the header (if any) and
# the indented output to stderr. The output quotes what the check found (a
# secret, an owner name), so it must not sit at a fixed, world-readable /tmp
# path: mktemp makes a 0600 file with a random name, and the EXIT trap removes
# it on every path. No private file, no check: block rather than fall back.
LAYER_TMP=""
trap 'rm -f "${LAYER_TMP:-}"' EXIT
run_layer() {
  local label="$1" header="$2" indent="$3"; shift 3
  if ! LAYER_TMP="$(mktemp "${TMPDIR:-/tmp}/agentbrain-$label.XXXXXX")"; then
    echo "✗ pre-commit (vault/) BLOCKED: cannot create a private temp file for the $label check (TMPDIR=${TMPDIR:-/tmp})." >&2
    exit 1
  fi
  if "$@" >"$LAYER_TMP" 2>&1; then
    rm -f "$LAYER_TMP"; LAYER_TMP=""
    return 0
  fi
  echo "" >&2
  [ -z "$header" ] || echo "$header" >&2
  sed "s/^/$indent/" "$LAYER_TMP" >&2
  rm -f "$LAYER_TMP"; LAYER_TMP=""
  return 1
}

# --- layer 2: plaintext-secret scan -----------------------------------------
# Missing checkout or missing check → don't block on infrastructure; doctor
# remains the backstop. A present check that FAILS does block.
# The check resolves its vault from its own location, which is the checkout
# behind BRAIN_DIR/scripts and not necessarily BRAIN_DIR's vault (a fixture
# brain links scripts/ to a real checkout). Hand it the vault resolved above.
SECRET_CHECK="$BRAIN_DIR/scripts/checks/check-vault-private.sh"
if [ -x "$SECRET_CHECK" ]; then
  # An empty AGENTBRAIN_VAULT would fall through to the check's own checkout.
  if [ -z "$VAULT_DIR" ]; then
    echo "✗ pre-commit (vault/) BLOCKED: no vault resolved for the secret scan." >&2
    exit 1
  fi
  if ! run_layer secret-scan "✗ pre-commit (vault/) BLOCKED: possible plaintext secret in the vault." "    " \
      env AGENTBRAIN_VAULT="$VAULT_DIR" bash "$SECRET_CHECK"; then
    echo "  Bypass (use sparingly): COMMIT_SKIP_VALIDATE=1 git commit …" >&2
    exit 1
  fi
fi

# --- layer 3: owner material outside its space ------------------------------
# Ratchet, not amnesty: the baseline of pre-existing material is exempted in
# vault/.nda-allow, so this blocks what is NEW. Staged-only, so it stays cheap.
NDA_CHECK="$BRAIN_DIR/scripts/checks/check-nda.sh"
if [ -x "$NDA_CHECK" ]; then
  if ! run_layer nda "" "  " bash "$NDA_CHECK" --staged; then
    echo "  Bypass (use sparingly): COMMIT_SKIP_VALIDATE=1 git commit …" >&2
    exit 1
  fi
fi

# --- layer 4: invisible characters carried in from outside -------------------
# The vault is read back by agents at session start, so imported text is
# untrusted input. Zero-width characters typically arrive with bulk imports
# (chat exports, pasted web text), not with notes anyone typed. Staged-only,
# so this gates what is new.
INTAKE_CHECK="$BRAIN_DIR/scripts/checks/check-intake.sh"
if [ -x "$INTAKE_CHECK" ]; then
  if ! run_layer intake "" "  " bash "$INTAKE_CHECK" --staged; then
    echo "  Fix zero-width residue: bash $INTAKE_CHECK --fix <file>" >&2
    echo "  Bypass (use sparingly): COMMIT_SKIP_VALIDATE=1 git commit …" >&2
    exit 1
  fi
fi

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# setup.sh — Initialize agentBrain in-place and install agent pointers.
# A modular orchestrator: each step is a self-contained subscript that also runs standalone.
# Preconditions first (dependency check, install base AGENTBRAIN_HOME, active-brain alias,
# brain CLI on PATH), then the labelled steps, in this order:
#   Private vault (must precede Structure, which requires the vault/ symlink)
#   Structure
#   Brain config (must precede templates — UUID5 ids depend on brain.json namespace)
#   Templates and preferences
#   Agent CLIs and tools (optional, opt-in — agentBrain Harness first, Pi second)
#   Connecting your AI tools (pointers + skills + behaviors for detected agents)
#   AgentBrain Harness integration and autostart (optional, when installed)
#   Git hooks
#   Git identity
#   Health check
#   Pi configuration (optional, when Pi is installed)
#   Validation (doctor)
#   Daily self-improving loop (optional; launchd on macOS, a systemd --user timer
#     on Linux/WSL, the Windows Task Scheduler on WSL without systemd)
#   Default add-ons
#   Optional add-ons (none ticked; each brings its own tools)
#   Developer tools by intent (optional)
#   Personalize (optional)
# Run once after cloning. Safe to re-run (idempotent).
# Important: this script never moves or renames the agentBrain checkout.

set -euo pipefail

# Ensure Homebrew is in PATH
if [ "$(uname)" = "Darwin" ] && [ -x /opt/homebrew/bin/brew ]; then
	eval "$(/opt/homebrew/bin/brew shellenv 2>/dev/null)"
elif [ -x /home/linuxbrew/.linuxbrew/bin/brew ]; then
	eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv 2>/dev/null)"
fi

VAULT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPTS="${VAULT}/scripts"
SETUP_DIR="${VAULT}/scripts/setup"

# ── Help ─────────────────────────────────────
for _arg in "$@"; do
	case "$_arg" in
	-h | --help)
		cat <<'EOF'
agentBrain setup — install agent connectors for this brain (idempotent).

Usage:
  ./setup.sh                 Install/refresh connectors for every detected AI tool.
  ./setup.sh --yes           Non-interactive (every prompt takes its own default; for
                             CI/agents). Nothing runs with sudo: a missing package is
                             named with its install command instead.
  ./setup.sh --home=PATH     Install base for tool configs (default: $HOME). Advanced —
                             for sandbox/CI/alternate profiles; the agent CLIs read fixed
                             $HOME paths, so a non-$HOME base only suits those cases.
  ./setup.sh --move-to PATH  Relocate the agentBrain checkout (delegates to move-agentbrain.sh).
  -h, --help                 Show this help.

  ./setup.sh --vault=PATH    Point this checkout's private vault/ at a shared central
                             vault (so multiple checkouts share one knowledge store).
                             Default: $HOME/.agentBrain/vault, mounted through the vault/ symlink.

Environment:
  AGENTBRAIN_HOME=PATH       Same as --home= (flag wins if both are given).
  AGENTBRAIN_VAULT=PATH      Same as --vault= (the user-selected vault target mounted at vault/).
  AGENTBRAIN_VAULT_DIR=PATH  Compatibility alias for AGENTBRAIN_VAULT.
  AGENTBRAIN_LOCAL_DIR=PATH  Legacy compatibility alias for AGENTBRAIN_VAULT.
  AGENTBRAIN_SKIP_PI=1       Skip the optional Pi configuration step (headless/CI).
EOF
		exit 0
		;;
	esac
done

# ── Handle --move-to ────────────────────────
if [[ "${1:-}" == "--move-to" ]]; then
	if [[ -z "${2:-}" ]]; then
		echo "ERROR: --move-to requires a target path" >&2
		echo "Usage: scripts/setup/setup.sh --move-to /new/path/agentBrain" >&2
		exit 1
	fi
	exec "${SCRIPTS}/move-agentbrain.sh" "$2"
fi

export VAULT

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Capability helpers (platform_has, offer_install). Sourced best-effort — if the
# scripts are absent (very old checkout), the obsidian block falls through to the
# plain echo hint, so setup never hard-fails because of a missing capability lib.
# shellcheck source=scripts/lib/platform.sh
. "$VAULT/scripts/lib/platform.sh" 2>/dev/null || true
# shellcheck source=scripts/lib/capability-install.sh
. "$VAULT/scripts/lib/capability-install.sh" 2>/dev/null || true

# ── Non-interactive mode ─────────────────────
# --yes/-y/--non-interactive or AGENTBRAIN_ASSUME_YES=1 auto-confirms prompts (full
# unattended setup — e.g. an AI agent that already has the user's consent). Without it, a
# non-TTY run SKIPS consequential prompts with an agent-readable note, so the agent can ask
# the user and re-run with --yes (rather than the script hanging or silently deciding).
ASSUME_YES=false
[ "${AGENTBRAIN_ASSUME_YES:-}" = "1" ] && ASSUME_YES=true
for _arg in "$@"; do
	case "$_arg" in
	--yes | -y | --non-interactive) ASSUME_YES=true ;;
	esac
done

# confirm <prompt> [<skip-note>] [<default Y|N>]
# shellcheck disable=SC1091
. "${VAULT}/scripts/installer/prompt-helper.sh"

confirm() {
	local prompt="$1" note="${2:-}" default="${3:-N}"
	if [ "$ASSUME_YES" = true ]; then
		return 0
	fi
	# Prompt on the terminal even when stdin is a pipe (curl | bash): /dev/tty.
	local tty_src=""
	if [ -t 0 ]; then tty_src=/dev/stdin
	elif [ -e /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; then tty_src=/dev/tty; fi
	if [ -n "$tty_src" ]; then
		# Shared question layer: vertical numbered Yes/No with orientation.
		local layout="no"; [ "$default" = "Y" ] && layout="yes"
		if ab_prompt_confirm --default "$layout" "$prompt"; then return 0; fi
		return 1
	fi
	echo "[non-interactive] skipped: $prompt"
	[ -n "$note" ] && echo "  -> $note"
	echo "  -> re-run with --yes (or AGENTBRAIN_ASSUME_YES=1) to proceed, or ask the user."
	return 1
}

# Detect platform
PLATFORM="unknown"
if [ "$(uname)" = "Darwin" ]; then
	PLATFORM="macOS"
elif [ -n "${WSL_DISTRO_NAME:-}" ]; then
	PLATFORM="WSL (${WSL_DISTRO_NAME})"
elif [ "$(uname)" = "Linux" ]; then
	PLATFORM="Linux"
fi

# ── Install base ─────────────────────────────
# Where each AI tool's config lives (~/.claude, ~/.gemini, ~/.pi, …). Defaults to $HOME
# silently — that is what the agent CLIs actually read, so it is the right answer for
# normal installs and not worth a prompt. Override only for sandbox/test/CI/alternate
# profiles, via --home=PATH or the AGENTBRAIN_HOME env var. (The install validation sets
# AGENTBRAIN_HOME to a throwaway dir, which is exactly how it stays isolated.)
for _arg in "$@"; do
	case "$_arg" in
	--home=*) AGENTBRAIN_HOME="${_arg#--home=}" ;;
	esac
done
AGENTBRAIN_HOME="${AGENTBRAIN_HOME:-$HOME}"
AGENTBRAIN_HOME="${AGENTBRAIN_HOME/#\~/$HOME}" # expand a leading ~
mkdir -p "$AGENTBRAIN_HOME"
export AGENTBRAIN_HOME

# ── Shared private vault (optional) ──────────────────────────
# Where the private vault lives. vault/ in the checkout is always a symlink:
# unset = ~/.agentBrain/vault (under AGENTBRAIN_HOME), set = that path. Either
# way every checkout (e.g. live + dev) shares one knowledge store. Resolved by
# setup-vault.sh below.
for _arg in "$@"; do
	case "$_arg" in
	--vault=*) AGENTBRAIN_VAULT="${_arg#--vault=}" ;;
	esac
done
export AGENTBRAIN_VAULT="${AGENTBRAIN_VAULT:-}"
# Propagate the confirm-default to subscripts (separate processes can't see the function).
[ "$ASSUME_YES" = true ] && export AGENTBRAIN_ASSUME_YES=1

# ── Active-brain alias ───────────────────────
# Agents are pointed at this stable, switchable symlink (default ~/agentBrain),
# so `brain use dev|live` later flips ONE link instead of rewriting every pointer.
# Created pointing at the checkout setup runs from; only if absent, so a deliberate
# `brain use` choice is never clobbered.
BRAIN_ALIAS="${AGENTBRAIN_HOME}/agentBrain"
# ensure_brain_alias <alias> <checkout>: the alias must resolve to an agentBrain
# checkout. Absent: create it. Dangling: repair after confirmation. Another
# checkout: keep it (a deliberate `brain use`). Anything else (an old install
# that was a plain directory, a vault cloned there by mistake): stop and say
# how to fix it. An unchecked alias would route every pointer setup writes
# (skill links, client pointers) through something that is not a checkout.
ensure_brain_alias() {
	local alias="$1" checkout="$2" target
	if [ -L "$alias" ] && [ ! -e "$alias" ]; then
		echo -e "${YELLOW}!${NC} ${alias} is a DANGLING symlink -> $(readlink "$alias") — agents would point into the void."
		if confirm "Re-point it at this checkout (${checkout})?" "Restore the old target, or re-run and confirm to re-link." Y; then
			ln -sfn "$checkout" "$alias"
			echo -e "${GREEN}Relinked${NC} ${alias} -> ${checkout}"
		else
			echo "  Restore the target or remove the link, then re-run setup."
			return 1
		fi
	elif [ ! -e "$alias" ]; then
		ln -sfn "$checkout" "$alias"
	elif [ ! -f "$alias/scripts/brain.sh" ]; then
		target="$(readlink "$alias" 2>/dev/null || printf '%s' "$alias")"
		echo -e "${YELLOW}!${NC} ${alias} exists but is not an agentBrain checkout (${target}: no scripts/brain.sh)."
		echo "  Every agent pointer setup writes goes through this alias, so it must be the checkout."
		echo "  Move it aside, then re-run:"
		echo "    mv '${alias}' '${alias}-old-$(date +%Y%m%d)' && ln -sfn '${checkout}' '${alias}'"
		return 1
	elif [ "$(cd -P "$alias" && pwd -P)" != "$(cd -P "$checkout" && pwd -P)" ]; then
		echo "  Note: ${alias} -> $(readlink "$alias") (another checkout; left as is, switch with: brain use)"
	fi
	return 0
}
ensure_brain_alias "$BRAIN_ALIAS" "$VAULT" || exit 1
export BRAIN_ALIAS

# Put the `brain` CLI (switch dev|live, status) on PATH — best-effort.
# A real install links into the user's ~/bin or ~/.local/bin. A sandbox
# (AGENTBRAIN_HOME != $HOME) never touches those, which would hijack the
# user's existing `brain` command; it gets the link in its own bin/ instead.
# That is how the release gate runs `brain` the way a user does, through the
# link, without touching the user's PATH (a helper sourced relative to an
# unresolved link breaks every `brain` command while the script path still
# passes).
BRAIN_BIN_DIR=""
if [ "$AGENTBRAIN_HOME" = "$HOME" ]; then
	[ -d "$HOME/bin" ] && BRAIN_BIN_DIR="$HOME/bin"
	[ -z "$BRAIN_BIN_DIR" ] && [ -d "$HOME/.local/bin" ] && BRAIN_BIN_DIR="$HOME/.local/bin"
else
	[ -d "$AGENTBRAIN_HOME/bin" ] && BRAIN_BIN_DIR="$AGENTBRAIN_HOME/bin"
fi
if [ -n "$BRAIN_BIN_DIR" ]; then
	# shellcheck source=scripts/lib/cli-links.sh
	. "$VAULT/scripts/lib/cli-links.sh"
	brain_cli_setup "$BRAIN_BIN_DIR" "$VAULT"
else
	echo "Note: symlink $VAULT/scripts/brain.sh onto your PATH to use the 'brain' command."
fi

# The dir we just linked `brain` into must be on the INTERACTIVE shell's PATH too
# (~/.local/bin is not in macOS' default PATH; another tool's rc line may add it, or not).
# Idempotent, shell-aware — same pattern as the bun/brew persists.
#
# Only for real installs. A sandbox (AGENTBRAIN_HOME != $HOME) keeps the user's
# real $HOME, so the rc file here is the user's own; its throwaway bin dir
# belongs on this process's PATH only, never in that file.
if [ -n "$BRAIN_BIN_DIR" ]; then
	case ":$PATH:" in *":$BRAIN_BIN_DIR:"*) : ;; *) PATH="$BRAIN_BIN_DIR:$PATH" ;; esac
fi
if [ -n "$BRAIN_BIN_DIR" ] && [ "$AGENTBRAIN_HOME" = "$HOME" ]; then
	_rc=""
	case "${SHELL##*/}" in
		fish) command -v fish >/dev/null 2>&1 && fish -c "contains -- $BRAIN_BIN_DIR \$fish_user_paths; or fish_add_path -U $BRAIN_BIN_DIR" >/dev/null 2>&1 || true ;;
		bash) _rc="$HOME/.bashrc" ;;
		*)    _rc="$HOME/.zshrc" ;;
	esac
	if [ -n "$_rc" ] && ! grep -qF "$BRAIN_BIN_DIR" "$_rc" 2>/dev/null; then
		# shellcheck disable=SC2016  # literal $PATH wanted — the rc expands it at shell startup
		printf '
export PATH="%s:$PATH"
' "$BRAIN_BIN_DIR" >> "$_rc"
		echo "PATH persisted: $BRAIN_BIN_DIR -> ${_rc##*/}"
	fi
fi

echo ""
echo "agentBrain setup · ${PLATFORM}"
echo "${VAULT}"
# Only surface the install base when it's not the normal default (advanced/sandbox).
[ "${AGENTBRAIN_HOME}" != "$HOME" ] && echo "Config base: ${AGENTBRAIN_HOME}"
echo ""

# ── Precondition: dependencies check ────────────────────

# Preflight: presence + minimal version of everything ab and its advanced addons
# need (OS-gated). Skips what is already fine; gates on the bootstrap trio
# (Xcode CLT / git / python3) and guides the user instead of tripping a GUI prompt
# mid-run. Node/bun/brew are reported but not gated — setup installs those.
bash "${SCRIPTS}/checks/check-prerequisites.sh" || exit 1

# Recommended tools (nvm/Node, bun) — the preflight above only REPORTS them.
# Offer the platform-aware installer here so a Linux/WSL install is not left
# with hints pointing at a script that never ran (the platform bootstraps run
# it earlier, so this stays silent there). One consent, then unattended: the
# question shows the exact installers that consent starts (--plan). --yes
# installs them too (no sudo involved); Homebrew and sudo packages never are.
if ! command -v node &>/dev/null || ! command -v bun &>/dev/null; then
	_prq_plan="$(bash "${SCRIPTS}/tools/install-prerequisites.sh" --plan 2>/dev/null || true)"
	if [ -n "$_prq_plan" ]; then
		echo "Recommended core tools are missing. Installing them runs:"
		printf '%s\n' "$_prq_plan" | sed 's/^/    /'
	fi
	if confirm "Install the recommended core tools now?" "Later: bash scripts/tools/install-prerequisites.sh" Y; then
		AGENTBRAIN_ASSUME_YES=1 bash "${SCRIPTS}/tools/install-prerequisites.sh" || \
			echo -e "${YELLOW}!${NC} Recommended-tools install had issues. Later: bash scripts/tools/install-prerequisites.sh"
		# Loads tools installed seconds ago (rc edits are not sourced here).
		# shellcheck disable=SC1091
		source "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/_toolpaths.sh"
	else
		echo "  Skipped. Later: bash scripts/tools/install-prerequisites.sh"
	fi
fi

# git and python3 are gated by check-prerequisites.sh above; jq is the one
# dependency setup itself offers. addons.sh, the add-on registry and the
# event-bus need it. offer_install asks once and names the exact command (a
# sudo package install only runs after that yes, never under --yes); without
# jq setup goes on and says what stays unavailable until it is there.
if ! command -v jq &>/dev/null; then
	echo -e "${YELLOW}Missing${NC}  jq (needed by add-ons, the add-on registry and the event-bus)"
	# Under a platform bootstrap the tool step has already offered jq; asking again
	# repeats a question the user just answered.
	if [ "${AGENTBRAIN_BOOTSTRAP:-0}" != 1 ] && declare -f offer_install >/dev/null 2>&1; then offer_install jq || true; fi
	if ! command -v jq &>/dev/null; then
		echo -e "${YELLOW}!${NC} Continuing without jq: add-ons cannot be installed or enabled until it is there."
		echo "  Install jq, then re-run: bash scripts/setup.sh"
	fi
fi

# ── Labelled steps ─────────────────────────────────────────

# Setup is a modular orchestrator: each step is a self-contained subscript that also runs
# standalone (each resolves VAULT itself). Steps are labelled, not numbered — the set varies
# (optional agent-CLI install, optional Pi), so a fixed "N/6" would misrepresent.
log() { printf '\n→ %s\n' "$*"; }

# Vault MUST run before Structure: Structure requires vault/ to be the symlink
# to the private vault that setup-vault.sh creates.
log "Private vault"
bash "${SETUP_DIR}/setup-vault.sh"

log "Structure"
bash "${SETUP_DIR}/setup-structure.sh"

# Brain config MUST run before templates: templates carry {{uuid5}} placeholders
# that resolve via uuid5-gen.sh, which reads brain.json["namespace"].
log "Brain config"
bash "${SETUP_DIR}/setup-brain-config.sh"

log "Templates & preferences"
bash "${SETUP_DIR}/setup-templates.sh"

# Seed the generated session surface before wiring agent pointers. Fresh installs
# must not hand agents a dead startup-context link; the loop will refresh it later.
if [ -f "${SCRIPTS}/flow/update-startup-context.sh" ]; then
	bash "${SCRIPTS}/flow/update-startup-context.sh" || echo "  startup-context seed deferred to loop-tick"
fi

# Optional, opt-in: install agent CLIs the user doesn't have yet (agnostic — no agent is a
# default). Runs before connecting so freshly-installed agents get picked up below. Skips
# itself non-interactively (agentBrain never auto-installs an agent).
log "Agent CLIs and tools (optional)"
bash "${SCRIPTS}/tools/install-agent-clis.sh"

log "Connecting your AI tools"
export PLATFORM
bash "${SETUP_DIR}/setup-agent-integrations.sh"

# Optional ABH integration: use ABH's own plugin/profile mechanism so its web
# profile discovers agentBrain context, memory and skills without hand-copied paths.
if command -v abh >/dev/null 2>&1 && [ "${AGENTBRAIN_SKIP_ABH:-}" != 1 ]; then
	log "AgentBrain Harness integration (optional)"
	bash "${SETUP_DIR}/setup-abh.sh"
	# Autostart offer — always visible, honest default (No; a login service is opt-in).
	if [ -t 0 ] || { [ -e /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; }; then
		log "Harness Web autostart (optional)"
		_st="$(bash "${SETUP_DIR}/setup-abh-autostart.sh" status 2>/dev/null || true)"
		case "$_st" in
			*enabled*)
				if ab_prompt_choose --default keep "Harness Web autostart is ON. What should we do?" \
					keep "keep — start at login" disable "disable — no auto-start"; then
					if [ "$REPLY_ID" = keep ]; then echo "  Kept."; else bash "${SETUP_DIR}/setup-abh-autostart.sh" disable; fi
				fi
				;;
			*)
				if ab_prompt_confirm --default no "Start the agentBrain Harness Web UI automatically at login?"; then
					bash "${SETUP_DIR}/setup-abh-autostart.sh" enable
				else
					echo "  Skipped. Later: brain harness autostart enable"
				fi
				;;
		esac
	fi
fi

# No separate local-AI step: ollama comes with the add-on that needs it
# (runtime_requires, offered when you enable it) or with the devtools intent
# local-ai. Offering it here as well would ask the same question twice.

log "Git hooks"
bash "${SETUP_DIR}/setup-git-hooks.sh"

log "Git identity"
# The vault autosync and spaces COMMIT; a clean machine has no git identity yet
# ("Author identity unknown"). Guarantee one here, so the first commit cannot
# fail — /onboard's identity step then confirms/refines it.
if [ -z "$(git config user.name 2>/dev/null)" ] || [ -z "$(git config user.email 2>/dev/null)" ]; then
	echo -e "${YELLOW}No git identity configured${NC} — commits (vault autosync, spaces) need user.name + user.email."
	# Unattended (--yes) has a terminal under wsl.exe, but nobody to type a name into it.
	if [ ! -t 0 ] || [ "$ASSUME_YES" = true ]; then
		echo "  Skipped (non-interactive). Set later: git config --global user.name / user.email — /onboard will also offer this."
	else
		ab_prompt_text --required "Your name for commits"; _gid_name="$REPLY"
		ab_prompt_text --required "Your email for commits"; _gid_email="$REPLY"
		if [ -n "$_gid_name" ] && [ -n "$_gid_email" ]; then
			git config --global user.name "$_gid_name"
			git config --global user.email "$_gid_email"
			echo -e "${GREEN}✓${NC}  git identity set (global): ${_gid_name} <${_gid_email}>"
		else
			echo "  Skipped — set it later; /onboard will offer this."
		fi
	fi
else
	echo "git identity: $(git config user.name) <$(git config user.email)>"
fi

log "Health check"
bash "${SETUP_DIR}/setup-validation.sh"

# ── Pi configuration (owned here; the platform bootstraps call setup.sh for it) ──
# configure-pi installs/updates Pi, links extension skills, generates the
# extension tsconfig and validates. Its macOS-only pieces (keychain,
# secrets-helper) self-guard on other platforms.
# Pi is asked about in one place: the agent CLI menu above. An installed Pi is
# configured without a question (wiring, like the other agents); a Pi that is
# not installed was declined there and is not offered again. Unattended (--yes)
# keeps installing it, which is what AGENTBRAIN_SKIP_PI=1 opts out of.
# Tools the menu installed seconds ago are not on this shell's PATH yet.
# shellcheck disable=SC1091
[ -f "${SCRIPTS}/lib/_toolpaths.sh" ] && source "${SCRIPTS}/lib/_toolpaths.sh"
if [ "${AGENTBRAIN_SKIP_PI:-}" = 1 ]; then
	echo "  Skipped by AGENTBRAIN_SKIP_PI=1. Later: bash scripts/configure-pi.sh"
elif [ "$ASSUME_YES" != true ] && ! command -v pi >/dev/null 2>&1; then
	echo "  Pi is not installed (offered in the agent CLI menu). Later: bash scripts/configure-pi.sh"
else
	if ! bash "${SCRIPTS}/configure-pi.sh"; then
		echo -e "${YELLOW}!${NC} Pi configuration failed. Fix it with: bash scripts/configure-pi.sh" >&2
		exit 1
	fi
fi

# ── Validation (owned here, like Pi configuration) ──
# Setup-phase: an un-onboarded vault is the EXPECTED state here — the
# onboarding check reports "pending" instead of failing the fresh install.
if [ "${AGENTBRAIN_SKIP_DOCTOR:-}" = 1 ]; then
	echo "  Skipped by AGENTBRAIN_SKIP_DOCTOR=1. Run doctor separately after setup."
else
	# --user: setup validates this install. A release carries no framework
	# tests, so the full doctor cannot run on one; on a source checkout
	# run it separately with `brain doctor --dev`.
	AGENTBRAIN_SETUP_PHASE=1 bash "${SCRIPTS}/doctor.sh" --user --summary
fi

# ── Setup complete ─────────────────────────────────────────

echo ""
echo "Setup complete."

# ── Optional: daily self-improving loop ──────────────────────────────────────
# The loop runs loop-tick.sh once a day: captures findings, renders the triage
# backlog, and refreshes startup-context so every session starts fresh.
# Opt-in: the job is never installed silently — the user must choose. A launchd
# job on macOS, a systemd --user timer on Linux/WSL, a Windows scheduled task on
# WSL without systemd; --status says which state we are in (0 installed, 1 not,
# 3 no usable scheduler, e.g. WSL with neither systemd nor the Task Scheduler).
if [ "${AGENTBRAIN_HOME}" = "$HOME" ]; then
	_loop_rc=0; bash "${SETUP_DIR}/setup-launchd-loop.sh" --status >/dev/null 2>&1 || _loop_rc=$?
	if [ "$_loop_rc" = 1 ]; then
		echo ""
		echo -e "${BLUE}Self-improving loop${NC} — runs loop-tick.sh once daily (captures findings,"
		echo "  renders triage backlog, refreshes startup-context). A background job (launchd / systemd --user)."
		if confirm "Enable the daily self-improving loop?" "Install later: bash scripts/setup/setup-launchd-loop.sh" N; then
			if bash "${SETUP_DIR}/setup-launchd-loop.sh"; then
				echo -e "${GREEN}✓${NC} Daily loop enabled."
			else
				echo -e "${YELLOW}!${NC} Loop install had issues. Run manually: bash scripts/setup/setup-launchd-loop.sh"
			fi
		else
			echo "  Skipped. Enable later: bash scripts/setup/setup-launchd-loop.sh"
		fi
	elif [ "$_loop_rc" = 3 ]; then
		# Say why the loop is not offered (WSL: how to turn systemd on), then move on.
		# Only the explanation: running the installer here would schedule the job.
		echo ""
		( . "${SETUP_DIR}/../lib/systemd-user.sh" && sdu_unavailable_message "the daily loop" ) 2>&1 | sed 's/^/  /' || true
		echo "  Daily loop not offered. Later: bash scripts/setup/setup-launchd-loop.sh"
	fi
fi

# ── Default add-ons ──────────────────────────────────────────────────────────
# The add-ons a fresh install is meant to have, pre-ticked so unticking is the
# action. Skipped under the installer, which makes the same offer in its own
# flow; asking twice is worse than not asking.
if [ "${AGENTBRAIN_INSTALLER:-0}" != "1" ] && [ -x "${SETUP_DIR}/setup-default-addons.sh" ]; then
	bash "${SETUP_DIR}/setup-default-addons.sh" || \
		echo -e "${YELLOW}!${NC} Default add-ons step had issues. Later: brain addons"
fi

# ── Optional add-ons ─────────────────────────────────────────────────────────
# The registry add-ons a fresh install does not carry, none ticked. Picking one
# installs it, asks its privacy question and offers the tools it declares
# (runtime_requires); nothing is installed for an add-on nobody picked.
# Skipped under the installer, which makes the same offer in its own flow.
if [ "${AGENTBRAIN_INSTALLER:-0}" != "1" ] && [ -x "${SETUP_DIR}/setup-optional-addons.sh" ]; then
	log "Optional add-ons"
	bash "${SETUP_DIR}/setup-optional-addons.sh" || \
		echo -e "${YELLOW}!${NC} Optional add-ons step had issues. Later: brain addons"
fi

# ── Optional: developer tools, by intent ─────────────────────────────────────
# Core is what agentBrain needs to run and installs unconditionally. Devtools
# are what a PROJECT needs, so asking "which tools?" is the wrong question: the
# design rule is intent first, capability second. setup-devtools.sh asks what
# you are going to do and installs the capability set for it.
#
# Placed after every installation and before the personalize wizard, which is
# deliberately the closing step: technical output must not interrupt the human
# questions.
# Skipped under the installer: it makes this offer itself, later in its own flow.
if [ "${AGENTBRAIN_INSTALLER:-0}" != "1" ] && [ -x "${SETUP_DIR}/setup-devtools.sh" ]; then
	echo ""
	echo -e "${BLUE}Developer tools${NC} — optional, per project need."
	echo "  Intents: mail (local mail catcher), container, python, local-ai."
	if confirm "Pick developer tools now?" "Install later: bash scripts/setup/setup-devtools.sh" N; then
		bash "${SETUP_DIR}/setup-devtools.sh" || \
			echo -e "${YELLOW}!${NC} Devtools step had issues. Run later: bash scripts/setup/setup-devtools.sh"
	else
		echo "  Skipped. Later: bash scripts/setup/setup-devtools.sh <intent>"
	fi
fi

# Core onboarding WITHOUT an AI model: the fixed-choice intake as terminal menus
# (scripts/onboard-wizard.sh). Deliberately the CLOSING step — after Pi config
# and the loop, so no technical output ever interrupts the human questions.
# Under the installer it is the installer's last question instead (its add-on
# and devtools offers come after this script), so it is not asked here.
# Optional — /onboard inside an agent later deepens via its skip-if-done contract.
if [ "${AGENTBRAIN_INSTALLER:-0}" != "1" ]; then
	log "Personalize (optional)"
	if bash "${SCRIPTS}/checks/check-onboarding.sh" >/dev/null 2>&1; then
		echo "Already personalized — /onboard can refine anytime."
	elif [ "$ASSUME_YES" = true ]; then
		# confirm says yes under --yes, and the wizard would then wait at a terminal nobody is at.
		echo "Unattended (--yes) — skipped. Later: brain onboard — or /onboard inside your agent."
	elif [ -t 0 ] || { [ -e /dev/tty ] && ( : < /dev/tty ) 2>/dev/null; }; then
		if confirm "Personalize your brain now? (2 minutes, no AI needed)" "Run later: brain onboard — or /onboard inside your agent." Y; then
			bash "${SCRIPTS}/onboard-wizard.sh" || echo "  Wizard skipped/failed — /onboard inside your agent covers the same ground."
		else
			echo "  Skipped. Later: brain onboard — or /onboard inside your agent."
		fi
	else
		echo "Non-interactive — skipped. Later: brain onboard — or /onboard inside your agent."
	fi
fi

# Next steps
echo ""
echo "Next:"
echo "  /onboard                  personalize preferences, addons and locale (run inside your agent)"
echo "  brain status              what's connected (dev/live)"
echo "  brain doctor              re-check health anytime"
echo "  brain wire                re-link skills + Pi after an update or rename"
echo "  brain addons              browse and enable add-ons"
if command -v abh >/dev/null 2>&1; then
	echo "  brain harness             start the agentBrain Harness web interface"
	echo "  brain harness autostart  optional login/boot service (enable|status|disable)"
else
	echo "  agentBrain Harness        optional — first option in the Agent CLIs/tools menu"
fi
echo "  brain --help              the full CLI (update, channel, addons, ...)"
# Surface onboarding completeness: make "installed but not
# personalized" visible, instead of a hint that is easy to ignore.
if [ "${AGENTBRAIN_INSTALLER:-0}" != "1" ] && ! bash "${SCRIPTS}/checks/check-onboarding.sh" >/dev/null 2>&1; then
	echo ""
	echo -e "${YELLOW}⚠ Installed, but your brain is not personalized yet.${NC}"
	echo "  Run /onboard inside your agent — or 'bash scripts/checks/check-onboarding.sh' to see what's missing."
fi
# The brain IS a ready-made Obsidian vault — offer the human viewer here.
if [ "${AGENTBRAIN_HOME}" = "$HOME" ]; then
	if [ -n "${WSL_DISTRO_NAME:-}" ] && declare -f platform_has >/dev/null 2>&1; then
		# WSL: Obsidian lives on the Windows side and reaches the vault through
		# the WSL share. platform_has sees a Windows install (lib/windows.sh);
		# offer_install uses winget.exe when it is reachable.
		# shellcheck source=scripts/lib/windows.sh
		. "${SCRIPTS}/lib/windows.sh"
		_win_vault="$(win_to_windows "${VAULT}" || true)"
		if [ -z "$_win_vault" ]; then
			_win_vault="$(printf '\\\\wsl$\\%s%s' "${WSL_DISTRO_NAME}" "$(printf '%s' "${VAULT}" | tr '/' "\\\\")")"
		fi
		platform_has obsidian || offer_install obsidian || true
		if ! platform_has obsidian; then
			echo "  Obsidian: install it on the Windows side (winget install Obsidian.Obsidian),"
			echo "  then open the vault via ${_win_vault}"
		elif [ "$ASSUME_YES" != true ] && confirm "Open the vault in Obsidian now?" "Later: Obsidian > Open folder as vault > ${_win_vault}" Y; then
			_ob_rc=0; win_obsidian_open "${VAULT}" || _ob_rc=$?
			case "$_ob_rc" in
				0) echo "  Obsidian opened the vault: ${_win_vault}" ;;
				3) echo "  Obsidian does not know this vault yet. In its vault list choose"
				   echo "  'Open folder as vault' and paste: ${_win_vault}" ;;
				*) echo "  Could not reach Obsidian from WSL. Open folder as vault: ${_win_vault}" ;;
			esac
		else
			echo "  Obsidian (graph + search): open folder as vault ${_win_vault}"
		fi
	elif declare -f platform_has >/dev/null 2>&1 && platform_has obsidian; then
		echo "  Obsidian (graph + search): ${VAULT}"
	elif declare -f offer_install >/dev/null 2>&1; then
		# Always visible: present -> keep/update/reinstall/skip; absent -> install offer.
		offer_install obsidian || echo "  Obsidian (https://obsidian.md), then open: ${VAULT}"
	else
		echo "  Obsidian (https://obsidian.md), then open: ${VAULT}"
	fi
fi

#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# install-prerequisites.sh — Install developer tools for agentBrain.
# Platform-aware: nvm, Node LTS (via nvm) and bun install everywhere
# (portable curl installers); Homebrew + Brewfile tools are macOS-only and
# skip themselves elsewhere: the linux-arms for these tools live in the
# capability pattern (scripts/lib/capability-install.sh + scripts/setup/setup-devtools.sh).
# These tools are useful regardless of which AI client you use.
# Pi itself is installed by scripts/configure-pi.sh.
# Idempotent — safe to re-run.
#
# Called by: scripts/installer/bootstrap/macos.sh (macOS) and setup.sh's recommended-tools
# offer (all platforms). Also runs standalone after a machine reset.

set -euo pipefail

AGENTBRAIN_DIR="${AGENTBRAIN_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
PI_CONFIG_SOURCE="${PI_CONFIG_SOURCE:-$AGENTBRAIN_DIR/system/pi-config}"

# Capability pattern: platform detection + per-OS install arms (cascaded config).
# shellcheck source=scripts/lib/platform.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/platform.sh"
# shellcheck source=scripts/lib/capability-install.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/capability-install.sh"

# Version policy: install the LATEST bun by default (like Node LTS) so a fresh
# install never ships stale tools; check-prerequisites.sh guards a minimum floor.
# Set AGENTBRAIN_BUN_VERSION to PIN an exact version for
# reproducible/CI installs.
BUN_VERSION="${AGENTBRAIN_BUN_VERSION:-}"

# The pipe-to-shell installers, exactly as they run. Every question that leads
# to one names it, and setup's offer shows them (--plan) before its yes.
NVM_INSTALL_CMD='curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.1/install.sh | bash'
BUN_INSTALL_CMD='curl -fsSL https://bun.sh/install | bash'
[ -n "$BUN_VERSION" ] && BUN_INSTALL_CMD="$BUN_INSTALL_CMD -s bun-v${BUN_VERSION}"
# shellcheck disable=SC2016  # shown and run literally; the $( ) is the installer's own form
BREW_INSTALL_CMD='/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'

export AGENTBRAIN_DIR PI_CONFIG_SOURCE

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'
DIM='\033[2m'
# shellcheck disable=SC1091
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../installer/prompt-helper.sh"

# User-scoped tool paths: detect what is already installed (possibly earlier this
# same run) instead of re-offering it; rc edits are not sourced in this process.
# shellcheck disable=SC1091
source "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/_toolpaths.sh"
# bun's installer prints "Manually add ..." and does NOT persist PATH — do it
# idempotently, shell-aware (same pattern as the locale persist in the onboard
# skill): bash -> .bashrc, fish -> universal path, zsh/other -> .zshrc.
persist_bun_path() {
	[ -d "$HOME/.bun/bin" ] || return 0
	local rc=""
	case "${SHELL##*/}" in
		fish)
			if command -v fish >/dev/null 2>&1; then
				# shellcheck disable=SC2016  # $fish_user_paths is fish syntax — fish expands it, not this shell
				fish -c 'contains -- ~/.bun/bin $fish_user_paths; or fish_add_path -U ~/.bun/bin' >/dev/null 2>&1 || true
			fi
			return 0 ;;
		bash) rc="$HOME/.bashrc" ;;
		*)    rc="$HOME/.zshrc" ;;
	esac
	if ! grep -q 'BUN_INSTALL' "$rc" 2>/dev/null; then
		# shellcheck disable=SC2016  # literal $VARS wanted: the rc expands them at shell startup
		printf '\nexport BUN_INSTALL="$HOME/.bun"\nexport PATH="$BUN_INSTALL/bin:$PATH"\n' >> "$rc"
	fi
}
persist_bun_path

log() { printf '\n==> %s\n' "$*"; }
# Guided mode: one line of what+why before each step (installer first choice).
explain() { [ "${AGENTBRAIN_EXPLAIN:-}" = 1 ] && printf '%b\n' "${DIM:-\033[2m}   \xe2\x84\xb9 $*\033[0m" >&2 || true; }
warn() { printf '\n%bWARN%b: %s\n' "${YELLOW}" "${NC}" "$*" >&2; }
ok() { printf '%b%s%b\n' "${GREEN}" "$*" "${NC}"; }

# ── nvm / Node LTS ────────────────────────────────────────────────────────────

load_nvm() {
	export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
	if [[ -s "$NVM_DIR/nvm.sh" ]]; then
		# nvm.sh is not set -u clean: it reads variables such as PROVIDED_VERSION
		# without a default, which under this script's set -euo pipefail stops the
		# run with "unbound variable". Source it with -u off, then turn -u back on.
		set +u
		# shellcheck disable=SC1091
		. "$NVM_DIR/nvm.sh"
		set -u
		return 0
	fi
	return 1
}

# decide_tool <label> <detected: yes|no> <version-or-empty> [<install command>]
# Prints an honest detection line (to stderr), then asks. Echoes: install | update | keep | skip.
# Honors AGENTBRAIN_ASSUME_YES=1 and non-TTY (never hangs). With a command, the
# question names it: install and update run exactly that.
decide_tool() {
	local label="$1" det="$2" ver="${3:-}" cmd="${4:-}" ans
	# Numbered enum input (consistent with /onboard pick-lists): digits never
	# collide on shared initials (ask/auto!); unique letters accepted as bonus.
	if [ "$det" = yes ]; then
		printf '  %b\xe2\x9c\x93%b %-10s %bdetected%b%s\n' "${GREEN}" "${NC}" "$label" "${DIM}" "${NC}" "${ver:+ ($ver)}" >&2
		{ [ "${AGENTBRAIN_ASSUME_YES:-}" = 1 ] || [ ! -t 0 ]; } && { echo keep; return; }

		# update re-runs the tool's installer — update and reinstall coincide here.
		# The id IS the word this function echoes, so nothing maps a row onto a
		# meaning. Two menus of different lengths live in this one function and
		# confusing them is one edit away.
		if ab_prompt_choose "${label}: what should we do?${cmd:+ (update runs: $cmd)}" \
			keep   "keep — present and fine" \
			update "update/reinstall — fetch latest" \
			skip   "skip — continue without changes"; then
			echo "$REPLY_ID"
		else echo keep; fi
	else
		printf '  %b\xe2\x80\xa2%b %-10s %bnot found on this system%b\n' "${YELLOW}" "${NC}" "$label" "${DIM}" "${NC}" >&2
		[ "${AGENTBRAIN_ASSUME_YES:-}" = 1 ] && { echo install; return; }
		[ ! -t 0 ] && { echo skip; return; }

		if ab_prompt_choose "${label}: what should we do?${cmd:+ (install runs: $cmd)}" \
			install "install — install it now" \
			skip    "skip — continue without it"; then
			echo "$REPLY_ID"
		else echo install; fi
	fi
}

install_nvm() {
	# Plug into the shared decision tree, like Homebrew/bun further down.
	# decide_tool installs under AGENTBRAIN_ASSUME_YES and answers "skip" without
	# a terminal, so this question never waits and never fails the run.
	case "$(decide_tool nvm no "" "$NVM_INSTALL_CMD")" in
		install | update)
			log "Installing nvm"
			eval "$NVM_INSTALL_CMD"
			load_nvm || return 1
			return 0
			;;
	esac

	return 1
}

# Node's Linux builds need libatomic.so.1, and a bare Ubuntu cloud image does not ship it.
# `command -v node` is no proof that node starts: without libatomic the binary is on PATH
# while every node call fails.
libatomic_install_cmd() {
	if command -v apt-get >/dev/null 2>&1; then echo "apt-get update -qq || exit 1; apt-get install -y libatomic1"
	elif command -v dnf >/dev/null 2>&1; then echo "dnf install -y libatomic"
	elif command -v yum >/dev/null 2>&1; then echo "yum install -y libatomic"
	elif command -v zypper >/dev/null 2>&1; then echo "zypper --non-interactive install libatomic1"
	elif command -v apk >/dev/null 2>&1; then echo "apk add libatomic"
	fi
}

# Someone can answer: a terminal, and not an unattended --yes run.
_prereq_can_ask() { [ "${AGENTBRAIN_ASSUME_YES:-}" != 1 ] && [ -t 0 ]; }

# _root_install <label> <cmd> <why>: a package install that needs root. As root (a
# container, CI) it just runs. Otherwise it asks once, naming the exact sudo command,
# default no, and runs it with sudo on yes; under --yes or without a terminal it never
# runs sudo and names the command for later.
_root_install() {
	local label="$1" cmd="$2" why="$3"
	if [ "$(id -u)" = 0 ]; then
		log "Installing $label ($why)"
		sh -c "$cmd"
		return
	fi
	if ! _prereq_can_ask; then
		warn "$why. Install it: sudo sh -c '$cmd', then rerun (an unattended run never uses sudo)."
		return 1
	fi
	printf '  %b%s%b: %s. Installing it needs administrator rights:\n    sudo sh -c '"'"'%s'"'"'\n' "${YELLOW}" "$label" "${NC}" "$why" "$cmd" >&2
	if ab_prompt_confirm --default no "Run this with sudo now?"; then
		log "Installing $label"
		sudo sh -c "$cmd"
		return
	fi
	warn "Skipped. Install it later: sudo sh -c '$cmd', then rerun."
	return 1
}

ensure_node_runs() {
	local err cmd
	err="$(node -v 2>&1 >/dev/null)" && return 0
	case "$err" in
		*libatomic*) ;;
		*) warn "node is installed but does not start: $err"; return 1 ;;
	esac
	cmd="$(libatomic_install_cmd)"
	if [ -z "$cmd" ]; then
		warn "node needs libatomic.so.1 and no known package manager was found. Install it, then rerun."
		return 1
	fi
	_root_install libatomic "$cmd" "node needs libatomic.so.1" || return 1
	if node -v >/dev/null 2>&1; then ok "libatomic installed; node $(node -v) starts"; return 0; fi
	warn "node still does not start after installing libatomic: $(node -v 2>&1 | head -1)"
	return 1
}

ensure_node_package_manager() {
	explain "Node (via nvm): needed for Pi and agent CLIs (npm install). nvm keeps Node per-user, no sudo."
	# Prefer user-scoped nvm Node/npm over any system Node.
	load_nvm || true

	if command -v npm >/dev/null 2>&1; then
		ensure_node_runs || exit 1
		printf '  %b\xe2\x9c\x93%b %-10s %bdetected%b (%s, npm %s)\n' "${GREEN}" "${NC}" "node" "${DIM}" "${NC}" "$(node -v 2>/dev/null)" "$(npm --version)"
		ok "Node/npm ready"
		return
	fi

	if ! command -v nvm >/dev/null 2>&1; then
		install_nvm || {
			warn "npm unavailable. Install nvm, then: nvm install --lts && nvm use --lts"
			exit 1
		}
	fi

	log "Installing Node LTS via nvm"
	nvm install --lts
	# nvm is not nounset-safe on all releases (notably its `use --lts`
	# path references PROVIDED_VERSION before initializing it). Keep the parent
	# script strict, but isolate this third-party shell function.
	set +u
	nvm use --lts
	set -u

	ensure_node_runs || exit 1
	if ! command -v npm >/dev/null 2>&1; then
		warn "npm still unavailable after nvm setup. Open a new shell or source ~/.nvm/nvm.sh, then rerun."
		exit 1
	fi

	ok "npm $(npm --version) available (nvm)"
}

# ABH profile plugins are managed by pnpm. Keep it user-scoped through the
# already prepared nvm npm, so ABH setup never fails after the optional install.
ensure_pnpm() {
	if command -v pnpm >/dev/null 2>&1; then
		ok "pnpm kept ($(pnpm --version 2>/dev/null))"
		return 0
	fi
	log "Installing pnpm (needed for ABH profile plugins)"
	npm install -g pnpm
	command -v pnpm >/dev/null 2>&1 || { warn "pnpm install failed — ABH integration will be skipped"; return 1; }
	ok "pnpm $(pnpm --version 2>/dev/null) available"
}

# ── Homebrew ──────────────────────────────────────────────────────────────────

# Install Homebrew if missing (macOS). brew provides the Brewfile tools (jq,
# git-lfs, …) and is otherwise absent on a clean Mac. Homebrew's installer uses
# sudo, so it runs only after a yes to a question that names it, and never
# unattended (--yes) or without a terminal: then the command is shown.
ensure_homebrew() {
	[ "$(uname)" = "Darwin" ] || return 0
	explain "Homebrew: macOS package manager — provides jq, git-lfs etc. from the Brewfile. Without brew those tools are skipped."
	local det=no ver=""
	command -v brew >/dev/null 2>&1 && { det=yes; ver="$(brew --version | head -1 | awk '{print $2}')"; }
	if [ "$det" = no ] && ! _prereq_can_ask; then
		warn "Homebrew not found. Its installer uses sudo, so an unattended run does not start it. Install it: $BREW_INSTALL_CMD"
		return
	fi
	case "$(decide_tool Homebrew "$det" "$ver" "$BREW_INSTALL_CMD (uses sudo)")" in
		keep) persist_brew_shellenv; ok "Homebrew kept (${ver})"; return ;;
		skip) warn "Homebrew skipped — brew-managed tools (jq, git-lfs, …) are skipped"; return ;;
	esac
	log "Installing Homebrew"
	# sudo -v asks for the password once, on the terminal; NONINTERACTIVE=1 then
	# keeps the installer from asking its own "press RETURN" after the yes above.
	if ! sudo -v; then
		warn "Homebrew not installed: no administrator rights. Install it later: $BREW_INSTALL_CMD"
		return
	fi
	NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
	if [ -x /opt/homebrew/bin/brew ]; then eval "$(/opt/homebrew/bin/brew shellenv)"
	elif [ -x /usr/local/bin/brew ]; then eval "$(/usr/local/bin/brew shellenv)"; fi
	persist_brew_shellenv
	ok "Homebrew ready"
}

# Persist brew's shellenv for future shells (the brew installer only PRINTS the
# instruction). Idempotent; zsh -> ~/.zprofile, bash -> ~/.bash_profile (brew's
# own convention); other shells: brew's caveat covers it.
persist_brew_shellenv() {
	local bp="" rc=""
	if [ -x /opt/homebrew/bin/brew ]; then bp=/opt/homebrew/bin/brew
	elif [ -x /usr/local/bin/brew ]; then bp=/usr/local/bin/brew
	else return 0; fi
	case "${SHELL##*/}" in
		bash) rc="$HOME/.bash_profile" ;;
		fish) return 0 ;;
		*)    rc="$HOME/.zprofile" ;;
	esac
	if ! grep -q 'brew shellenv' "$rc" 2>/dev/null; then
		# shellcheck disable=SC2016  # the $( ) must stay literal — the rc evaluates it at shell startup
		printf '\neval "$(%s shellenv)"\n' "$bp" >> "$rc"
	fi
}

ensure_core_tools() {
	local core="git-lfs ripgrep fd jq yq shellcheck wget gh fzf"
	explain "Brewfile tools: jq (addons/event-bus), rg/fd (search) — per tool you see done vs missing."
	local brewfile="$PI_CONFIG_SOURCE/setup/Brewfile"
	[[ -f "$brewfile" ]] || return

	if ! command -v brew >/dev/null 2>&1; then
		if [ "$(uname)" = "Darwin" ]; then
			warn "Homebrew not found — skipping brew bundle. Install from https://brew.sh then rerun."
		fi
		log "Core tools via capability offers"
		# One question for every missing tool the package manager can install
		# (offer_install_many); the others are offered one by one.
		# shellcheck disable=SC2086  # word splitting is the list here
		offer_install_many $core || true
		return
	fi

	log "Homebrew tools (from Brewfile)"
	local have nm ans any_missing=0
	have="$(brew list -1 2>/dev/null || true)"
	while IFS= read -r ln; do
		case "$ln" in brew\ *|cask\ *) ;; *) continue ;; esac
		nm="$(printf '%s' "$ln" | sed -E 's/^(brew|cask) +"?([^"#]+)"?.*/\2/; s/ +$//; s#.*/##')"
		[ -n "$nm" ] || continue
		if printf '%s\n' "$have" | grep -qx "$nm"; then
			printf '  %b\xe2\x9c\x93%b %s %balready installed%b\n' "${GREEN}" "${NC}" "$nm" "${DIM}" "${NC}"
		else
			printf '  %b\xe2\x80\xa2%b %s %bto install%b\n' "${YELLOW}" "${NC}" "$nm" "${DIM}" "${NC}"; any_missing=1
		fi
	done < "$brewfile"
	if [ "$any_missing" -eq 0 ]; then ok "All Homebrew tools already present"; return; fi
	ans=install
	if [ "${AGENTBRAIN_ASSUME_YES:-}" != 1 ]; then
		if [ -t 0 ] && ab_prompt_confirm --default yes "Install the missing Homebrew tools?"; then ans=install; else ans=skip; fi
	fi
	if [ "$ans" = install ]; then log "Installing missing Homebrew tools"; brew bundle --file="$brewfile" --no-upgrade; ok "Homebrew tools installed"; else warn "Skipped the missing Homebrew tools"; fi
}

# ── install decision ───────────────────────────────────────────────────────────

# Decide whether to install a prereq. Testable: no curl, no read on the no-path.
# Proceed when AGENTBRAIN_ASSUME_YES=1, or on a TTY after a yes. Never in a bare
# non-TTY run (caller can re-run with --yes / AGENTBRAIN_ASSUME_YES=1).
_proceed_install() {
	[ "${AGENTBRAIN_ASSUME_YES:-}" = "1" ] && return 0
	if [ -t 0 ]; then
		ab_prompt_confirm --default no "Install $1 (fast runtime)?" && return 0 || return 1
	fi
	return 1
}

# ── bun ───────────────────────────────────────────────────────────────────────

# bun's official installer unpacks a zip and stops without unzip, which Ubuntu in WSL does
# not ship.
unzip_install_cmd() {
	if command -v apt-get >/dev/null 2>&1; then echo "apt-get update -qq || exit 1; apt-get install -y unzip"
	elif command -v dnf >/dev/null 2>&1; then echo "dnf install -y unzip"
	elif command -v yum >/dev/null 2>&1; then echo "yum install -y unzip"
	elif command -v zypper >/dev/null 2>&1; then echo "zypper --non-interactive install unzip"
	elif command -v apk >/dev/null 2>&1; then echo "apk add unzip"
	fi
}

ensure_unzip() {
	local cmd
	command -v unzip >/dev/null 2>&1 && return 0
	cmd="$(unzip_install_cmd)"
	if [ -z "$cmd" ]; then
		warn "unzip is missing and no known package manager was found. Install it, then rerun."
		return 1
	fi
	_root_install unzip "$cmd" "bun's installer needs unzip" || return 1
	command -v unzip >/dev/null 2>&1 && { ok "unzip installed"; return 0; }
	warn "unzip is still missing after installing it"
	return 1
}

ensure_bun() {
	explain "bun: JS runtime for the MCP server (brain_search) and several addons."
	local det=no ver=""
	command -v bun >/dev/null 2>&1 && { det=yes; ver="$(bun --version 2>/dev/null)"; }
	case "$(decide_tool bun "$det" "$ver" "$BUN_INSTALL_CMD")" in
		keep) ok "bun kept (${ver})"; return ;;
		skip) warn "bun skipped — addons needing bun may not work"; return ;;
	esac
	if ! ensure_unzip; then
		warn "bun skipped: its installer needs unzip — addons needing bun may not work"
		return
	fi
	if true; then
		# Latest by default; pin only when AGENTBRAIN_BUN_VERSION is set (the
		# official installer accepts a pinned release tag as its argument).
		log "Installing bun ${BUN_VERSION:-(latest)}"; eval "$BUN_INSTALL_CMD"
		export BUN_INSTALL="$HOME/.bun"
		case ":$PATH:" in *":$BUN_INSTALL/bin:"*) ;; *) PATH="$BUN_INSTALL/bin:$PATH" ;; esac
		persist_bun_path
		ok "bun installed (PATH loaded for this run + persisted for your shell)"
	fi
}

# ── main ──────────────────────────────────────────────────────────────────────

# --plan: the pipe-to-shell installers an unattended run would start here, one
# per line, so a caller can name them in its question before it says yes.
# Homebrew is not among them: an unattended run never starts it (sudo).
plan() {
	load_nvm || true
	if ! command -v npm >/dev/null 2>&1 && ! command -v nvm >/dev/null 2>&1; then echo "$NVM_INSTALL_CMD"; fi
	if ! command -v bun >/dev/null 2>&1; then echo "$BUN_INSTALL_CMD"; fi
	return 0
}

main() {
	[ "${1:-}" = --plan ] && { plan; return 0; }
	echo "========================================================================"
	echo "Developer tools"
	echo "========================================================================"
	ensure_homebrew
	ensure_node_package_manager
	ensure_pnpm
	ensure_core_tools
	ensure_bun
	echo ""
	ok "Developer tools done"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	main "$@"
fi

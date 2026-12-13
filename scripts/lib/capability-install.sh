#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# capability-install.sh -- provision half of the capability pattern. Sourceable,
# no side-effects on source. Pairs with platform.sh (the probe half).
# Depends on platform_os/platform_has being sourced first.
#
# This file is intentionally ASCII-only: non-ASCII bytes next to variable
# expansions have caused unbound-variable crashes under `set -u`.

# Homebrew lives in /opt/homebrew (Apple Silicon) or /usr/local (Intel), but a
# narrow PATH (ssh wrappers, non-login shells) hides it -- offers would then
# wrongly report "no install recipe". Probe the standard locations once.
if ! command -v brew >/dev/null 2>&1; then
	for _ab_brew in /opt/homebrew/bin /usr/local/bin; do
		if [ -x "$_ab_brew/brew" ]; then
			PATH="$_ab_brew:$PATH"
			export PATH
			break
		fi
	done
	unset _ab_brew
fi

# Linux package managers other than apt-get: the recipe for a capability under
# dnf, pacman, zypper or apk, empty when apt-get is the manager here (its recipes
# stay inline below) or the capability has no package. The first manager found
# wins, in the order installer/install.sh probes them. Package names differ per
# distro; the names below are those of Fedora, Arch Linux, openSUSE and Alpine
# (Arch Linux ARM lacks shellcheck; x86_64 Arch has it).
_capability_linux_pkg_cmd() {
	local pm="" c pkg
	for c in apt-get dnf pacman zypper apk; do
		command -v "$c" >/dev/null 2>&1 && { pm="$c"; break; } || :
	done
	case "$pm:$1" in
		apt-get:*|:*) return 0 ;;
		*:jq|*:ripgrep|*:fzf|*:git-lfs|*:ttyd|*:wget|*:tmux) pkg="$1" ;;
		dnf:fd) pkg=fd-find ;;
		*:fd) pkg=fd ;;
		dnf:shellcheck|zypper:shellcheck) pkg=ShellCheck ;;
		*:shellcheck) pkg=shellcheck ;;
		pacman:gh|apk:gh) pkg=github-cli ;;
		*:gh) pkg=gh ;;
		dnf:ffmpeg) pkg=ffmpeg-free ;;
		*:ffmpeg) pkg=ffmpeg ;;
		dnf:imagemagick|zypper:imagemagick) pkg=ImageMagick ;;
		*:imagemagick) pkg=imagemagick ;;
		*) return 0 ;;
	esac
	case "$pm" in
		dnf)    echo "sudo dnf install -y $pkg" ;;
		pacman) echo "sudo pacman -S --needed --noconfirm $pkg" ;;
		zypper) echo "sudo zypper --non-interactive install $pkg" ;;
		apk)    echo "sudo apk add $pkg" ;;
	esac
}

# WSL: a desktop app belongs on the Windows side, where its window and its file
# associations live, not in a WSLg Linux build. winget ships with Windows 10
# and 11 and is reachable as winget.exe through interop. The agreement flags
# keep it from asking on a stdin that offer_install points at /dev/null.
# Prints nothing off WSL or when winget.exe is not reachable.
_capability_winget_cmd() {
	[ "$(platform_flavor)" = wsl ] || return 0
	command -v winget.exe >/dev/null 2>&1 || return 0
	echo "winget.exe install --id $1 -e --accept-source-agreements --accept-package-agreements"
}

# OS-aware install command for a capability, or empty if none is known here.
# A "show-only" recipe (services, pipe-to-shell) is still returned as a string;
# offer_install decides whether it may auto-run (see run-safety below).
capability_install_cmd() {
	local os; os="$(platform_os)"
	if [ "$os" = linux ]; then
		local native; native="$(_capability_linux_pkg_cmd "$1")"
		if [ -n "$native" ]; then echo "$native"; return 0; fi
	fi
	case "$1" in
		obsidian)
			if [ "$os" = darwin ]; then command -v brew >/dev/null 2>&1 && echo "brew install --cask obsidian"
			elif [ -n "$(_capability_winget_cmd Obsidian.Obsidian)" ]; then _capability_winget_cmd Obsidian.Obsidian
			elif command -v flatpak >/dev/null 2>&1; then echo "flatpak install -y flathub md.obsidian.Obsidian"
			elif command -v snap >/dev/null 2>&1; then echo "sudo snap install obsidian --classic"; fi ;;
		vscode)
			if [ "$os" = darwin ]; then command -v brew >/dev/null 2>&1 && echo "brew install --cask visual-studio-code"
			elif [ -n "$(_capability_winget_cmd Microsoft.VisualStudioCode)" ]; then _capability_winget_cmd Microsoft.VisualStudioCode
			elif command -v snap >/dev/null 2>&1; then echo "sudo snap install code --classic"
			elif command -v flatpak >/dev/null 2>&1; then echo "flatpak install -y flathub com.visualstudio.code"; fi ;;
		vscodium)
			if [ "$os" = darwin ]; then command -v brew >/dev/null 2>&1 && echo "brew install --cask vscodium"
			elif [ -n "$(_capability_winget_cmd VSCodium.VSCodium)" ]; then _capability_winget_cmd VSCodium.VSCodium
			elif command -v snap >/dev/null 2>&1; then echo "sudo snap install codium --classic"
			elif command -v flatpak >/dev/null 2>&1; then echo "flatpak install -y flathub com.vscodium.codium"; fi ;;
		ollama)
			if [ "$os" = darwin ]; then command -v brew >/dev/null 2>&1 && echo "brew install ollama"
			else echo "curl -fsSL https://ollama.com/install.sh | sh"; fi ;;
		uv)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install uv"
			else echo "curl -LsSf https://astral.sh/uv/install.sh | sh"; fi ;;
		devbox)
			echo "curl -fsSL https://get.jetify.com/devbox | bash" ;;
		open-webui)
			echo "docker run -d -p 8080:8080 --name open-webui ghcr.io/open-webui/open-webui:main" ;;
		jq)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install jq"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y jq"
			fi ;;
		mailpit)
			if [ "$os" = darwin ]; then
				command -v brew >/dev/null 2>&1 && echo "brew install mailpit"
			elif command -v docker >/dev/null 2>&1; then
				echo "docker run -d --name mailpit -p 8025:8025 -p 1025:1025 axllent/mailpit"
			else
				local mparch; mparch="$(platform_arch)"; [ "$mparch" = x86_64 ] && mparch=amd64
				echo "curl -fsSL https://github.com/axllent/mailpit/releases/latest/download/mailpit-linux-${mparch}.tar.gz | sudo tar -xz -C /usr/local/bin mailpit"
			fi ;;
		ripgrep)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install ripgrep"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y ripgrep"
			fi ;;
		fd)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install fd"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y fd-find"
			fi ;;
		yq)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install yq"
			else
				local yarch; yarch="$(platform_arch)"; [ "$yarch" = x86_64 ] && yarch=amd64
				echo "curl -fsSL https://github.com/mikefarah/yq/releases/latest/download/yq_linux_${yarch} | sudo tee /usr/local/bin/yq >/dev/null && sudo chmod +x /usr/local/bin/yq"
			fi ;;
		shellcheck)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install shellcheck"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y shellcheck"
			fi ;;
		wget)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install wget"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y wget"
			fi ;;
		fzf)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install fzf"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y fzf"
			fi ;;
		gh)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install gh"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y gh"
			fi ;;
		ffmpeg)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install ffmpeg"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y ffmpeg"
			fi ;;
		imagemagick)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install imagemagick"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y imagemagick"
			fi ;;
		git-lfs)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install git-lfs"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y git-lfs"
			fi ;;
		yt-dlp)
			# apt's yt-dlp is chronically stale: on linux use the pinned binary.
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install yt-dlp"
			else
				echo "sudo curl -fsSL https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp && sudo chmod a+rx /usr/local/bin/yt-dlp"
			fi ;;
		colima)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install colima docker"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y docker.io"
			fi ;;
		ttyd|tmux)
			if [ "$os" = darwin ] && command -v brew >/dev/null 2>&1; then echo "brew install $1"
			elif command -v apt-get >/dev/null 2>&1; then echo "sudo apt-get install -y $1"
			fi ;;
	esac
	# No recipe for this combination is not an error: callers test for empty
	# output, not the exit code. Without this the function inherits the exit of
	# the last failing branch (an if/elif without else, or a `command -v X &&`),
	# and a call like `cmd="$(capability_install_cmd mailpit)"` aborts the
	# caller under set -e, as in install-agent-clis.sh or a test that mocks
	# platform_os to an os whose package manager is missing here.
	return 0
}

# OS-aware reinstall command (the install recipe, re-run). Empty when unknown.
capability_reinstall_cmd() {
	local c; c="$(capability_install_cmd "$1")"
	case "$c" in
		brew\ install\ --cask\ *) echo "${c/install\ --cask/reinstall --cask}" ;;
		brew\ install*)           echo "${c/install/reinstall}" ;;
		*) echo "$c" ;;
	esac
}

# Is systemd PID 1 here? (sd_booted: /run/systemd/system exists.) WSL without
# [boot] systemd=true has systemctl on PATH but no running systemd.
_cap_systemd_booted() { [ -d /run/systemd/system ]; }
# Ollama's Linux install.sh writes a SYSTEM unit (User=ollama), not a user unit,
# and enables it itself when systemd runs. Distro packages use the vendor dirs.
_cap_ollama_unit() {
	[ -f /etc/systemd/system/ollama.service ] || [ -f /usr/lib/systemd/system/ollama.service ] \
		|| [ -f /lib/systemd/system/ollama.service ]
}

# Service-start command for a capability (empty = nothing to start).
# A binary alone is a half install: Ollama needs its daemon serving.
capability_start_cmd() {
	local os; os="$(platform_os)"
	case "$1" in
		ollama)
			case "$os" in
				darwin) if command -v brew >/dev/null 2>&1; then echo "brew services start ollama"; fi ;;
				linux)
					# systemd as PID 1, and the unit Ollama's installer (or a package) ships.
					if _cap_systemd_booted; then
						if _cap_ollama_unit; then echo "sudo systemctl enable --now ollama"; fi
					fi ;;
			esac ;;
		colima)
			if [ "$os" = darwin ]; then echo "colima start"; else echo "sudo systemctl start docker"; fi ;;
	esac
}

# What to do when a daemon is down and capability_start_cmd has nothing to run
# (empty = no advice). Said out loud, so a half install is never silent.
capability_start_hint() {
	case "$1:$(platform_os)" in
		ollama:linux)
			if ! _cap_systemd_booted; then
				if [ "$(platform_flavor)" = wsl ]; then
					echo "systemd is not running in this WSL distro, so Ollama's service cannot start. Enable it in /etc/wsl.conf ([boot] systemd=true), run 'wsl --shutdown' from Windows and reopen; or run 'ollama serve' in a terminal."
				else
					echo "systemd is not running here, so there is no Ollama service to start: run 'ollama serve' (in a terminal or under your own supervisor)."
				fi
			else
				echo "no ollama.service found (Ollama's install.sh creates it: curl -fsSL https://ollama.com/install.sh | sh); or run 'ollama serve'."
			fi ;;
	esac
}

# Health probe: is the capability's runtime actually serving?
capability_health_cmd() {
	case "$1" in
		ollama) echo "curl -fsS -m 2 http://localhost:11434/" ;;
		mailpit) echo "curl -fsS -m 2 http://localhost:8025/api/v1/messages" ;;
		colima) echo "docker info" ;;
		*) : ;;
	esac
}

# After install/update/reinstall: make sure the daemon is actually up.
ensure_running() {
	local cap="$1"
	local hc; hc="$(capability_health_cmd "$cap")"
	[ -n "$hc" ] || return 0
	if eval "$hc" >/dev/null 2>&1; then
		echo "  $cap daemon: running"
		return 0
	fi
	local sc; sc="$(capability_start_cmd "$cap")"
	if [ -z "$sc" ]; then
		local hint; hint="$(capability_start_hint "$cap")"
		[ -n "$hint" ] || return 0
		echo "  $cap daemon is not running: $hint" >&2
		return 1
	fi
	echo "  Starting $cap daemon ($sc)"
	eval "$sc" </dev/null >/dev/null 2>&1 || true
	local _i
	for _i in 1 2 3 4 5; do
		if eval "$hc" >/dev/null 2>&1; then echo "  $cap daemon: running"; return 0; fi
		sleep 1
	done
	echo "  $cap daemon did not come up. Start it later: $sc" >&2
	return 1
}

# A recipe that is only shown (pipe-to-shell, sudo) never reaches ensure_running.
# Where its daemon cannot start afterwards (Linux/WSL without systemd: Ollama's
# install.sh then only warns), say so next to the recipe. With systemd the
# installer starts its own service, so nothing extra is said.
_cap_after_install_note() {
	[ "$(platform_os)" = linux ] || return 0
	_cap_systemd_booted && return 0
	local hint; hint="$(capability_start_hint "$1")"
	if [ -n "$hint" ]; then echo "  After installing: $hint" >&2; fi
	return 0
}

# True when a recipe is safe to auto-run on opt-in: a user-level package-manager
# install. Pipe-to-shell, services, and privilege-escalating (sudo) recipes are
# show-only (never auto-run) -- the sudo arm must precede the allow arm so e.g.
# "sudo snap install ..." is shown, not silently password-prompted mid-flow.
_recipe_auto_runnable() {
	case "$1" in
		*"| sh"*|*"| bash"*|*"docker "*|*"sudo "*) return 1 ;;
		brew\ *|*"flatpak "*|*"snap "*|winget.exe\ install\ *) return 0 ;;
		*) return 1 ;;
	esac
}

# True when a recipe is a plain package-manager install behind sudo: run after an
# explicit yes that names the command, never by default and never unattended.
# A pipe (a download unpacked as root) stays show-only.
_recipe_sudo_runnable() {
	case "$1" in
		*"|"*|*"docker "*) return 1 ;;
		"sudo apt-get install "*|"sudo dnf install "*|"sudo pacman -S "*|"sudo zypper "*|"sudo apk add "*|"sudo snap install "*) return 0 ;;
		*) return 1 ;;
	esac
}

# No question can be answered: no terminal, a forced decline (tests/CI), or an unattended
# --yes run, which under wsl.exe does have a terminal but nobody at it. Optional installs
# are then left for later, the same on every platform.
_cap_unattended() {
	[ "${AGENTBRAIN_ASSUME_NO:-0}" = 1 ] || [ "${AGENTBRAIN_ASSUME_YES:-0}" = 1 ] || [ ! -t 0 ]
}

# The prompt helper, loaded on first use. A caller that already has it (the
# installer embeds the same functions) keeps its own copy.
_cap_load_prompts() {
	declare -F ab_prompt_select >/dev/null 2>&1 && return 0
	# shellcheck source=../installer/prompt-helper.sh
	. "$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")" && pwd)/../installer/prompt-helper.sh"
}

# offer_install <capability>. One visible question, never a silent skip:
#   present -> keep / update / reinstall / skip (skip is the default)
#   absent  -> install / skip (No is the default)
# Exit: 0 available/kept/running, 1 declined/skipped, 2 recipe ran but still absent.
# Env AGENTBRAIN_ASSUME_NO=1 forces the non-interactive decline (tests/CI); an
# unattended AGENTBRAIN_ASSUME_YES=1 run declines the same way (see _cap_unattended).
offer_install() {
	local cap="$1" cmd
	# Present? Then offer maintenance -- same shape as the developer-tools
	# questions (bun/uv): keep / update / reinstall / skip (skip default).
	if platform_has "$cap"; then
		if _cap_unattended; then
			echo "  $cap present -- kept as is."
			return 0
		fi
		_cap_load_prompts
		# update comes from the INSTALL recipe (brew install -> brew upgrade);
		# deriving it from the reinstall recipe would yield "brew reupgrade".
		local icmd; icmd="$(capability_install_cmd "$cap")"
		local up=""
		case "$icmd" in brew\ *) up="${icmd/install/upgrade}" ;; esac
		cmd="$(capability_reinstall_cmd "$cap")"
		local re="$cmd"
		# Detected -> the honest default is to change nothing (skip).
		if ! ab_prompt_select --default 4 "$cap: what should we do?" \
			"keep -- present and fine" "update -- fetch latest" \
			"reinstall -- run the installer again" "skip -- continue without changes"; then
			return 0
		fi
		# REPLY is the zero-based row index: 0=keep, 1=update, 2=reinstall, 3=skip.
		case "$REPLY" in
			0) return 0 ;;
			1)
				if [ -n "$up" ]; then
					echo "  Updating $cap (brew upgrade)"
					eval "$up" </dev/null || true
					platform_has "$cap" && { ensure_running "$cap"; return 0; }
					echo "  $cap update ran but is still absent." >&2
					return 2
				fi
				echo "  No update recipe for $cap -- kept as is."
				return 0 ;;
			2)
				# The same run-safety gate as a fresh install: choosing "reinstall"
				# is the yes for a user-level package-manager recipe; a sudo recipe
				# asks again and names the command; anything else (pipe-to-shell,
				# a download unpacked as root) is only shown.
				if [ -z "$re" ]; then
					echo "  No reinstall recipe for $cap -- kept as is."
					return 0
				fi
				if _recipe_auto_runnable "$re"; then
					echo "  Reinstalling $cap ($re)"
					eval "$re" </dev/null || true
				elif _recipe_sudo_runnable "$re"; then
					echo "  Reinstalling $cap needs administrator rights:" >&2
					echo "    $re" >&2
					# No </dev/null here: sudo asks for the password on the terminal.
					if ! ab_prompt_confirm --default no "Run this with sudo now?"; then
						echo "  Skipped. Later: $re" >&2
						return 1
					fi
					eval "$re" || true
				else
					echo "  Reinstall $cap yourself (not auto-run for safety):" >&2
					echo "    $re" >&2
					return 1
				fi
				platform_has "$cap" && { ensure_running "$cap"; return 0; }
				echo "  $cap reinstall ran but is still absent." >&2
				return 2 ;;
			*) echo "  Skipped. $cap stays as is."; return 1 ;;
		esac
	fi
	cmd="$(capability_install_cmd "$cap")"
	if [ -z "$cmd" ]; then
		echo "  $cap not found -- no install recipe for this OS. See its docs." >&2
		return 1
	fi
	if _cap_unattended; then
		echo "  $cap not found. Later: $cmd" >&2
		_cap_after_install_note "$cap"
		return 1
	fi
	if _recipe_auto_runnable "$cmd"; then
		_cap_load_prompts
		# stdin from /dev/null: the recipe (e.g. brew) must run non-interactively --
		# its own "proceed? [y/n]" prompts would otherwise collide with our terminal.
		if ab_prompt_confirm --default no "Install $cap now?"; then
			eval "$cmd" </dev/null || true
			if platform_has "$cap"; then
				ensure_running "$cap"
				return 0
			fi
			echo "  $cap install ran but is still absent." >&2
			return 2
		fi
		echo "  Skipped. Later: $cmd" >&2
		return 1
	elif _recipe_sudo_runnable "$cmd"; then
		_cap_load_prompts
		echo "  $cap not found. Installing it needs administrator rights:" >&2
		echo "    $cmd" >&2
		# No </dev/null here: sudo asks for the password on the terminal.
		if ab_prompt_confirm --default no "Run this with sudo now?"; then
			eval "$cmd" || true
			if platform_has "$cap"; then
				ensure_running "$cap"
				return 0
			fi
			echo "  $cap install ran but is still absent." >&2
			return 2
		fi
		echo "  Skipped. Later: $cmd" >&2
		_cap_after_install_note "$cap"
		return 1
	else
		echo "  $cap not found. Run this yourself (not auto-run for safety):" >&2
		echo "    $cmd" >&2
		_cap_after_install_note "$cap"
		return 1
	fi
}

# offer_install_many <capability>...: offer_install for a list, with one
# question instead of one per tool where that is possible. The missing tools
# whose recipe is a plain sudo package install for the same package manager
# are combined into one command; that command is named, asked once (default
# no) and never run unattended. Everything else goes through offer_install.
# Exit: 0 when every capability is present afterwards, 1 otherwise.
offer_install_many() {
	local cap cmd prefix="" pkgs="" caps="" rest="" missing=0
	for cap in "$@"; do
		if platform_has "$cap"; then
			echo "  $cap already present"
			continue
		fi
		cmd="$(capability_install_cmd "$cap")"
		case "$cmd" in
			*"|"*|*"&&"*|*";"*) ;;
			"sudo apt-get install -y "*|"sudo dnf install -y "*|"sudo pacman -S --needed --noconfirm "*|"sudo zypper --non-interactive install "*|"sudo apk add "*)
				if [ -z "$prefix" ] || [ "$prefix" = "${cmd% *}" ]; then
					prefix="${cmd% *}"; pkgs="$pkgs ${cmd##* }"; caps="$caps $cap"
					continue
				fi ;;
		esac
		rest="$rest $cap"
	done
	if [ -n "$pkgs" ]; then
		cmd="$prefix$pkgs"
		if _cap_unattended; then
			echo "  Not found:$caps. Later: $cmd" >&2
		else
			_cap_load_prompts
			echo "  Not found:$caps. Installing them needs administrator rights:" >&2
			echo "    $cmd" >&2
			# No </dev/null here: sudo asks for the password on the terminal.
			if ab_prompt_confirm --default no "Run this with sudo now?"; then
				eval "$cmd" || true
			else
				echo "  Skipped. Later: $cmd" >&2
			fi
		fi
		for cap in $caps; do platform_has "$cap" || missing=1; done
	fi
	for cap in $rest; do offer_install "$cap" || missing=1; done
	return "$missing"
}

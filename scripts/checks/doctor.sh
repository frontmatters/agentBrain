#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# agentBrain doctor: holistic health check for public framework + private local layer when present.
# Usage:
#   bash scripts/checks/doctor.sh                 # full check: framework plus the vault checks
#   bash scripts/checks/doctor.sh --ci            # CI-safe: skips local-only checks
#   bash scripts/checks/doctor.sh --user          # install health only (what `brain doctor` runs)
#   bash scripts/checks/doctor.sh --list          # print the selected checks, run nothing
#   bash scripts/checks/doctor.sh --summary       # compact output
#   bash scripts/checks/doctor.sh --verbose       # full output including path lists
#   bash scripts/checks/doctor.sh --pi-lens-strict # fail on Pi-lens review warnings too
#   bash scripts/checks/doctor.sh --with-selftest # also run the agent-agnostic selftest
#   bash scripts/checks/doctor.sh --all           # doctor + selftest (same as --with-selftest)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.." && pwd)"
# shellcheck source=scripts/lib/vault.sh
. "$ROOT_DIR/scripts/lib/vault.sh"
CALLER_PWD="$(pwd -P 2>/dev/null || echo ?)"
cd "$ROOT_DIR"

# Where this run happens, so a pasted doctor output is self-describing: the
# checkout, the vault it mounts, the caller's cwd and TMPDIR, and the tools that
# do the work.
doctor_context() {
	printf '  checkout: %s\n' "$ROOT_DIR"
	printf '  vault:    %s\n' "$(cd -P "$VAULT_DIR" 2>/dev/null && pwd -P || echo '(none)')"
	printf '  cwd/tmp:  %s · %s\n' "$CALLER_PWD" "${TMPDIR:-/tmp}"
	printf '  env:      AGENTBRAIN_HOME=%s SETUP_PHASE=%s · %s · git %s · %s\n' "${AGENTBRAIN_HOME:-default}" "${AGENTBRAIN_SETUP_PHASE:-0}" "$(bash --version | head -1 | sed -E 's/GNU bash, version ([0-9.]+).*/bash \1/')" "$(git --version | awk '{print $3}')" "$(uname -sm)"
}

# ── Parse flags ──────────────────────────────
CI_MODE=false
VERBOSE=false
SUMMARY=false
PI_LENS_STRICT=false
WITH_SELFTEST=false
FIX=false
FAST=false
USER_MODE=false
LIST_ONLY=false

for arg in "$@"; do
	case "$arg" in
	--ci) CI_MODE=true ;;
	--verbose) VERBOSE=true ;;
	--summary) SUMMARY=true ;;
	--pi-lens-strict) PI_LENS_STRICT=true ;;
	--with-selftest|--all) WITH_SELFTEST=true ;;
	--fix) FIX=true ;;
	--fast) FAST=true ;;
	--user) USER_MODE=true ;;
	--list) LIST_ONLY=true ;;
	*)
		echo "Unknown flag: $arg" >&2
		exit 1
		;;
	esac
done

# ── Auto-repair (mechanical class) before diagnosing ──
if [ "$FIX" = true ] && [ -x scripts/fix.sh ]; then
	printf '\n▶ fix (auto-repair)\n'
	bash scripts/fix.sh
fi

# ── Checks ───────────────────────────────────

# Framework checks — always run
# One doctor at a time. Four of the tests below plant fixtures with fixed
# names in the real vault; a second doctor running concurrently (the pre-push
# hook's, or a manual one) trips over them and fails for no reason in the
# code.
# realpath: symlink-proof. scripts/doctor.sh is a shim into scripts/checks/,
# and through it dirname says "scripts", one level too high.
# shellcheck source=scripts/lib/lock.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/lock.sh"
# A full doctor takes several minutes; a second one that stops waiting and
# runs anyway shares the vault with the first, and their fixtures collide.
[ "$LIST_ONLY" = true ] || acquire_lock doctor 900 || { echo "doctor: another doctor holds the lock (waited 15 min); not running two on one vault" >&2; exit 1; }
# Tests build git fixtures. Under a hook from a linked worktree, GIT_DIR points
# at the real checkout and every fixture command would land there.
# shellcheck source=scripts/lib/git-env.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/git-env.sh"
clear_git_env
# shellcheck source=scripts/lib/repo-snapshot.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/repo-snapshot.sh"
# shellcheck source=scripts/lib/agent-dirs.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/agent-dirs.sh"
# shellcheck source=scripts/lib/addons-path.sh
. "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../lib/addons-path.sh"
SECRET_GUARD_DIR="$(addon_dir secret-guard)"

# The full list below runs in a source checkout. A release ships without
# scripts/tests/ and the framework-only checks; there it runs --user.
framework_checks=(
	"bash scripts/privacy-scan.sh tracked"
	"bash scripts/checks/check-version.sh"
	"bash scripts/tests/test-version-rc.sh"  # read-side supports canonical RC versions
	"bash scripts/checks/check-readmes.sh"
	"bash scripts/checks/check-license.sh"
	"bash scripts/checks/check-addons.sh"
	"bash scripts/checks/check-addon-distribution.sh"
	"bash scripts/checks/check-signposts.sh --tree" # public changelogs never say what a cleanup removed
	"bash scripts/checks/check-essential-pins.sh" # each essential add-on has one pinned offline-minimum version
	"bash scripts/checks/check-deprecations.sh"
	"bash scripts/checks/check-explainers.sh"
	"bash scripts/checks/check-architecture.sh"
	"bash scripts/checks/check-learnings-structure.sh"
	"bash scripts/checks/check-enforcement.sh"
	"bash scripts/checks/check-function-exit.sh"
	"bash scripts/checks/check-known-traps.sh"
	"bash scripts/checks/check-token-argv.sh" # tracked source must not put variable secrets in argv
	"bash scripts/checks/check-vault-assertion.sh"
	"bash scripts/checks/check-frontmatter.sh"
	"bash scripts/checks/check-product-notes.sh"
	"bash scripts/checks/check-verifiability.sh"
	"bash scripts/checks/run-negative-cases.sh"
	"bash scripts/checks/check-skill-relations.sh"
	"bash scripts/checks/check-skills-index.sh"
	"bash scripts/checks/check-skills-catalogue.sh" # add-on skills named by their id with a description; registry index lag is a warning
	"bash scripts/tests/test-check-skills-catalogue.sh" # the catalogue check fails a misnamed add-on skill, only warns on registry lag
	"bash scripts/checks/check-skill-experimental.sh" # experiments older than 60 days with fewer than 2 uses ask for a decision (warning only)
	"bash scripts/tests/test-check-skill-experimental.sh" # stale, malformed and deprecated+experimental blocks warn; never a failure
	"bash scripts/checks/check-ksc.sh"
	"bash scripts/checks/check-source-paths.sh"
	"bash scripts/checks/check-writing-style.sh"
	"bash scripts/checks/check-session-schema.sh"
	"bash scripts/checks/check-preference-scopes.sh"
	"bash scripts/checks/check-node-bootstrap.sh"
	"bash scripts/checks/check-bash32.sh" # no bash 4 constructs: macOS /bin/bash is 3.2
	"bash scripts/checks/check-addon-imports.sh" # addon imports stay inside the addon or go through @agentbrain/lib
	"bash scripts/checks/check-lifecycle-scripts.sh"
	"bash scripts/checks/check-session-update-quiet.sh"
	"bash scripts/checks/check-client-pointers.sh"
	"bash scripts/tests/test-addons.sh"
	"python3 \"$SECRET_GUARD_DIR/tests/test-secret-guard.py\"" # pre-tool scanner and isolated hook installation
	"bash scripts/tests/test-addons-vault-resolver.sh"  # enable/disable and skill linking find the vault through vault.sh, like check-skill-links
	"bash scripts/tests/test-addons-path.sh"  # one runtime resolver for an addon dir: state wins, then bundled
	"bash scripts/tests/test-skill-sync-guard.sh"  # a foreign add-on state never prunes the real agent skill dirs
	"bash scripts/tests/test-addons-registry-auth.sh"  # a private registry: token by reference, never in argv, only to its own origin
	"bash scripts/tests/test-addon-kind.sh"  # every add-on manifest names a kind and carries the fields that kind requires
	"bash scripts/tests/test-channel-resolve.sh"
	"bash scripts/tests/test-channel-next.sh"  # public next selects RC tags only
	"bash scripts/tests/test-editors.sh"
	"bash scripts/tests/test-install-ps1.sh"  # Windows entry point: WSL2 + distro, then the Linux installer (stub wsl.exe; skips without pwsh)
	"bash scripts/tests/test-windows.sh"  # the Windows side from WSL: profile, apps, winget, Obsidian, Cursor (stubbed interop)
	"bash scripts/checks/check-links.sh"
	"bash scripts/checks/check-symlinks.sh"
	"bash scripts/checks/check-events.sh"
	"bash scripts/checks/check-path-naming.sh"
	"bash scripts/checks/check-agnostic.sh"
	"bash scripts/checks/check-doctor.sh"
	"bash scripts/checks/check-launchd-templates.sh"
	"bash scripts/checks/check-rules-pointer-sync.sh"
	"bash scripts/checks/check-vault-config.sh"
	"bash scripts/checks/check-prompt-cache-hygiene.sh"
	"bash scripts/checks/check-english-sources.sh"
	"bash scripts/tests/test-pointer-guard.sh" # a client config linked into the checkout never gets the pointer appended
	"bash scripts/tests/test-bins-use-vault-resolver.sh" # add-on and skill bins find the vault through the resolver
	"bash scripts/tests/test-vault-runtime-routing.sh" # runtime scripts read and write the vault AGENTBRAIN_VAULT names
	"bash scripts/tests/test-onboard-web.sh" # the web onboarding writes the same files as the terminal wizard, loopback only
	"bash scripts/tests/test-install-offers-once.sh" # the install flow offers each tool in one place, and no add-on tool in the core
	"bash scripts/tests/test-addons-offerable.sh" # the optional add-ons step offers shipped-but-off and new registry add-ons, in a stable shape
	"bash scripts/tests/test-addon-doctor-tests.sh" # addon doctor declarations are enumerated and confined to the addon
	"bash scripts/tests/test-factory-naming.sh" # a factory is <tool>.factory; the registry finds it at any depth
	"bash scripts/tests/test-note-id-real-vault-path.sh" # a wrong note id is refused through the vault link, the real vault path and the hook link
	"bash scripts/tests/test-uninstall-leftovers.sh" # uninstall removes agent files setup created and keeps the user's
	"bash scripts/tests/test-uninstall-pi-links.sh" # uninstall removes only Pi links that point into this checkout
	"bash scripts/tests/test-pi-wrapper-loop.sh" # the Pi wrapper skips cmux shims and itself, and refuses an exec loop; fake pi scripts only
	"bash scripts/tests/test-cli-links.sh" # checkout CLI links and startup check use throwaway HOME
	"bash scripts/tests/test-move-agentbrain.sh" # move-agentbrain with a stub doctor: confirm, editor dirs, abort
	"bash scripts/tests/test-doctor-fast.sh" # --fast skips the checks of this machine's installed config; the full doctor keeps them
	"bash scripts/tests/test-doctor-user.sh" # --user checks the install, not the source; brain doctor runs it, --dev the full list
	"bash scripts/tests/test-bootstrap-redirect.sh" # old Pi bootstrap entry point reaches the installer bootstrap; stub, installs nothing
	"bash scripts/tests/test-install-lightpanda.sh" # the Lightpanda reinstall prompt works and SKILL.md names shipped guides; stubs, installs nothing
	"bash scripts/tests/test-tool-update.sh" # isolated fake managers + process clock; never installs a real tool
	"bash scripts/tests/test-brain-menu-tool-update.sh" # bare-menu cascade tools -> tool -> check; read-only
	"bash scripts/tests/test-ssh-hosts.sh" # isolated private inventory and SSH config; never touches real hosts
)

# Pi-agent checks — only when Pi is installed
pi_lens_check="bash scripts/checks/check-pi-lens.sh"
if [ "$PI_LENS_STRICT" = true ]; then
	pi_lens_check="bash scripts/checks/check-pi-lens.sh --pi-lens-strict"
fi

pi_checks=()
if command -v pi >/dev/null 2>&1 || [ -d "$(pi_agent_dir)" ]; then
	pi_checks=(
		"$pi_lens_check"
		"bash scripts/checks/check-pi-extension-types.sh"
		"bash scripts/tests/test-pi-extensions.sh"
	)
else
	echo "pi not detected — skipping pi checks"
fi

# Each add-on may opt its isolated suites into the full doctor. The registry
# enumerator validates paths before returning commands; no add-on is special-cased.
addon_checks=()
while IFS= read -r addon_check; do
	[ -n "$addon_check" ] && addon_checks+=("$addon_check")
done < <(bash scripts/lib/addon-doctor-tests.sh)
public_checks=(${framework_checks[@]+"${framework_checks[@]}"} ${pi_checks[@]+"${pi_checks[@]}"} ${addon_checks[@]+"${addon_checks[@]}"})

local_checks=(
	"bash scripts/checks/check-onboarding.sh"   # onboarding completeness
	"bash scripts/checks/check-nda.sh --system" # owner names in the shipping layer
	"bash scripts/checks/check-tree-purity.sh"  # the public tree is framework + addons, nothing else
	"bash scripts/tests/test-onboard-choices.sh"   # onboarding fixed-choice schema
	"bash scripts/tests/test-onboard-identity.sh"   # onboarding identity template
	"bash scripts/tests/test-check-prerequisites.sh"   # prerequisites preflight (clean-install)
	# Validates the machine install (brain.json namespace, vault/, alias, git
	# hooks) — meaningless against a bare artifact checkout, so not in CI.
	"bash scripts/checks/check-anchors.sh"
	"bash scripts/checks/check-vault-private.sh"
	"bash scripts/checks/check-agentbrain-shared.sh"
	"bash scripts/checks/check-brain-review.sh --local"
	"bash scripts/checks/check-vault-content.sh"
	"bash scripts/checks/check-project-status-enum.sh"
	"bash scripts/checks/check-decisions.sh"   # ADR discipline: valid Status + mandatory Alternatives
	"bash scripts/checks/check-spec-version.sh"
	"bash scripts/checks/check-skill-links.sh"
	"bash scripts/checks/check-agent-pointers.sh"  # do the paths each agent is handed still exist?
	"bash scripts/checks/check-installed-pointers.sh" # read-only user light for every installed client
	"bash scripts/checks/check-shorthand.sh"
	"bash scripts/checks/check-brain-hide-forget.sh"
	"bash scripts/tests/test-path-naming-vault.sh" # path naming reads the vault through the vault/ link
	"bash scripts/tests/test-validate-staged-note-ids.sh" # commit-time id gate reads staged notes through the vault/ link
	"bash scripts/tests/test-validate-note-id.sh"
	"bash scripts/tests/test-vault-alias.sh"      # vault/ and local/ hash identically
	"bash scripts/tests/test-factory-paths.sh"    # checkout paths come from factory.json
	"bash scripts/tests/test-factory-obeya.sh"    # andon and obeya, from every kind of factory
	"python3 system/skills/factory-builder/bin/test-factory-profiles.py"   # standard and composite profiles read the same lanes in doctor and registry
	"bash scripts/tests/test-node-runtime-libs.sh"   # an installed node that cannot start is not ready (libatomic)
	"bash scripts/tests/test-bun-unzip.sh"           # bun's installer needs unzip; WSL Ubuntu lacks it
	"bash scripts/tests/test-prompt-text.sh"         # a text prompt opens fd 3 itself; no identity prompt under --yes
	"bash scripts/tests/test-prompt-unattended.sh"   # under --yes every prompt takes its default, never waits (helper + embedded)
	"bash scripts/tests/test-addon-brain-root-fresh-vault.sh" # a vault with no add-ons yet is a vault
	"bash scripts/tests/test-foreign-skills.sh"  # skills an agent has that agentBrain did not install are named
	"bash system/skills/remarkable/scripts/test-rm-batch.sh"    # reMarkable batch: preflight refuses before anything changes
	"bash system/skills/remarkable/scripts/test-rm-setup.sh"    # rmapi build per platform, installed only on a matching digest
	"bash system/skills/remarkable/scripts/test-rm-template.sh"  # page templates are well-formed PDFs
	"bash scripts/tests/test-factory-legacy.sh"   # a succeeded factory is archived, and its successor keeps its own history
	"bash scripts/tests/test-edge-identity.sh"    # an edge build can name itself
	"bash scripts/checks/check-vault-hygiene.sh" # foreign checkouts belong beside the vault
	"bash scripts/tests/test-vault-hygiene.sh"
	"bash scripts/tests/test-intake.sh"        # invisible characters, caught at the entry
	"bash scripts/tests/test-nda-redaction.sh" # the NDA report must not print what it protects
	"bash scripts/tests/test-commit-msg-gate.sh" # the commit-msg gates must actually execute
	"bash scripts/tests/test-em-dash-ratchet.sh" # the ratchet refuses new dashes, not touched lines
	"bash scripts/tests/test-namespace-anchor.sh" # the vault owns the UUID5 namespace; setup adopts, never overwrites
	"bash scripts/tests/test-installer-version.sh" # the installer banner names the installer, never the cwd
	"bash scripts/tests/test-installer-next.sh"  # public RC opt-in and pre-reset gate
	"bash scripts/tests/test-installer-refuses-factory.sh" # the installer never runs over a factory checkout
	"bash scripts/tests/test-bin-symlink.sh" # brain works through the ~/bin symlink
	"bash scripts/tests/test-setup-alias-guard.sh" # ~/agentBrain must be a checkout before setup writes pointers through it
	"bash scripts/tests/test-setup-rc-sandbox.sh" # a sandbox setup never persists its tmp bin dir into the user's real rc
	"bash scripts/tests/test-sandbox-run.sh" # sandbox-run fails when a protected skill folder changes
	"bash scripts/tests/test-doctor-reason-block.sh" # a failing check without keywords still gets a reason, on BSD and GNU grep
	"bash scripts/tests/test-pull-vault.sh" # session start pulls the vault (ff-only), quiet, never blocking
	"bash scripts/tests/test-pre-push-worktree.sh" # pre-push validates the pushed commit in its own worktree
	"bash scripts/tests/test-lineage-switch.sh"    # LAN and online sources are interchangeable; the source wins on tags
	"bash scripts/tests/test-env-hygiene.sh"       # a fixture test ignores the caller's VAULT / AGENTBRAIN_DIR
	"bash scripts/tests/test-setup-vault-leftover.sh" # a real local/ beside the vault link is set aside, never merged or deleted
	"bash scripts/tests/test-abh-integration.sh"                        # ABH integration contract, no network
	"bash scripts/tests/test-ask_or_forward.sh"                         # ask_or_forward tiers, non-TTY
	"bash scripts/tests/test-brain-update.sh"                           # brain-update against throwaway repos
	"bash scripts/tests/test-brain-update-next.sh"                      # stable↔RC FF, explicit switch and rollback
	"bash scripts/tests/test-capability-install.sh"                     # capability install helper
	"bash scripts/tests/test-offer-unattended.sh"                       # offer_install never asks under --yes, even with a terminal (wsl.exe)
	"bash scripts/tests/test-offer-sudo.sh"                             # a sudo package install runs after an explicit yes, never by default or under --yes; piped sudo stays show-only
	"bash scripts/tests/test-check-signposts.sh"                         # signpost sentences fail, neutral and feature text passes
	"bash scripts/tests/test-setup-no-sudo.sh"                          # setup.sh never runs sudo itself; jq goes through offer_install
	"bash scripts/tests/test-configure-pi-dead-node.sh"                 # a node that cannot start skips Pi instead of stopping the install
	"bash scripts/tests/test-configure-pi-broken-extension.sh"          # a broken extension is named and configure-pi carries on
	"bash scripts/tests/test-configure-pi-own-extensions.sh"            # Pi setup leaves a user's own extension links alone
	"bash scripts/tests/test-doctor-bash32.sh"                          # the doctor lists its checks under the bash a Mac ships
	"bash scripts/tests/test-configure-pi-no-pi.sh"                     # configure-pi runs to the end without Pi
	"bash scripts/tests/test-installer-flow.sh"                         # install.sh: no login shell or forced /dev/tty unattended; refuses a dirty checkout; personalize asked last
	"bash scripts/tests/test-dashboard-offer.sh"                        # setup offers the agent-dashboard once (default no, never under --yes), with tmux on Linux
	"bash scripts/tests/test-offer-install-many.sh"                     # missing sudo packages are offered in one question naming the combined command
	"bash scripts/tests/test-agent-clis-uninstall.sh"                   # 'mark all' never uninstalls; uninstalls are confirmed once
	"bash scripts/tests/test-prereq-pipe-installers.sh"                 # nvm, bun and Homebrew questions name the exact command; Homebrew never unattended
	"bash scripts/tests/test-check-cmdb-coverage.sh"                    # CMDB coverage check
	"bash scripts/tests/test-check-onboarding.sh"                       # check-onboarding unit tests
	"bash scripts/tests/test-setup-pi-once.sh"                       # Pi setup once, before doctor, fail closed
	"bash scripts/tests/test-configure-pi-skills.sh"                    # Pi skill linking and pruning
	"bash scripts/tests/test-addon-skill-roots.sh"                       # addon skills link from every addon source root
	"bash scripts/tests/test-skills-lib-keeps-vault.sh"                  # loading skills.sh keeps the vault a caller resolved
	"bash scripts/tests/test-report-orphans-vault.sh"                    # report-orphans reads the vault the resolver names
	"bash scripts/tests/test-pi-lens-nested-local.sh"                    # a project folder named local is not mistaken for the vault
	"bash scripts/tests/test-port-skills-hermes-vault.sh"                # the Hermes port finds the vault's skills through the resolver
	"bash scripts/checks/check-skill-tests.sh"                           # every test a skill ships with, discovered not listed
	"bash scripts/checks/check-sandbox-home.sh"                        # the release sandbox must stay a sandbox
	"bash scripts/checks/check-toolpaths.sh"                             # probe a user-scoped tool only after loading its paths
	"bash scripts/checks/check-agent-dirs.sh"                            # an agent config dir is resolved through scripts/lib/agent-dirs.sh, never spelled
	"bash scripts/checks/check-addon-dir.sh"                             # an addon dir is resolved through scripts/lib/addons-path.sh, never spelled
	"bash scripts/checks/check-addon-brain-root.sh"                      # an addon script reads AGENTBRAIN_DIR before walking up to scripts/lib
	"bash scripts/checks/check-exemptions.sh"                            # every exemption has a reason and an end date
	"bash scripts/tests/test-models-merge.sh"                            # models.json upsert never removes a provider
	"bash scripts/tests/test-skill-link-remedies.sh"                     # a failing check names a command that can fix it
	"bash scripts/tests/test-onboard-preserves.sh"                       # the wizard owns answer bullets, not the files
	"bash scripts/tests/test-onboard-wizard-default.sh"                 # a non-first default reaches prompt-helper as a one-based string
	"bash scripts/tests/test-decisions.sh"                              # check-decisions behaviour
	"bash scripts/tests/test-vault-var-names.sh"                        # one vault location, whichever name sets it
	"bash scripts/tests/test-report-index-root.sh"                     # index builders find root + vault from any cwd
	"bash scripts/tests/test-vault-help.sh"                           # help describes the resolved vault
	"bash scripts/tests/test-channel-picker.sh"                          # picking a channel selects that channel
	"bash scripts/tests/test-doctor-no-duplicates.sh"                    # each check listed once
	"bash scripts/tests/test-ext-verify.sh"                              # an extension row is judged by what the editor carries
	"bash scripts/tests/test-prereq-decision.sh"                        # the prerequisite prompt returns the chosen action
	"bash scripts/tests/test-prompt-choose.sh"                           # a menu returns meaning, not a position
	"bash scripts/tests/test-installer-prompts.sh"                      # installer prompt helper contract
	"bash scripts/tests/test-park-system.sh"                            # park and unpark round trip
	"bash scripts/tests/test-platform.sh"                               # platform.sh detection
	"bash scripts/tests/test-desktop.sh"                                # notify and open per OS, WSL included
	"bash scripts/tests/test-prompt-cache-hygiene.sh"                   # prompt cache hygiene
	"bash scripts/tests/test-report-stale.sh"                           # report-stale flags cold notes
	"bash scripts/tests/test-security-defaults.sh"                      # OWASP LLM defaults
	"bash scripts/tests/test-session-continuity.sh"                     # session archive naming
	"bash scripts/tests/test-session-digest.sh"                         # session-digest unit tests
	"bash scripts/tests/test-symlink-shim.sh"    # a commit staged through a symlink is not empty
	"bash scripts/tests/test-rename-space.sh"   # a slug rename leaves no old name and no broken id
	"bash scripts/tests/test-vault-hooks.sh"     # the vault hook a fresh install gets actually gates
	"bash scripts/tests/test-lock.sh"            # two doctors never share the vault fixtures
	"bash scripts/tests/test-repo-snapshot.sh"   # a check that touches the checkout is named
	"bash scripts/tests/test-factory-bundle.sh"  # a release carries its satellites, counted
	"bash scripts/tests/test-git-env.sh"         # a worktree hook's GIT_DIR never reaches a fixture
	"bash scripts/tests/test-tree-purity.sh"     # a tracked file outside the framework is refused
	"bash scripts/tests/test-private-skill-boundary.sh" # no .private file under public system/
	"bash scripts/tests/test-vault-lib.sh"       # one vault path definition, ratchet on the old spelling
	"bash scripts/tests/test-check-open-work.sh" # open git work -> findings; stand-in scan, no real repo
	"bash scripts/tests/test-post-checkout.sh" # a new worktree links the main vault and brain.json
	"bash scripts/checks/check-doc-paths.sh" # every path a public doc names exists (or is an example, a registry add-on, source-checkout material)
	"bash scripts/checks/check-vault-spelling.sh --docs" # prose names the vault as vault/, never local/ as a place
	"bash scripts/checks/check-vault-spelling.sh --count" # how many literal local/ paths remain
	"bash scripts/tests/test-new-note.sh"
	"bash scripts/tests/test-new-note-space.sh"
	"bash scripts/tests/test-queue.sh"
	"bash scripts/tests/test-remind.sh"
	"bash scripts/tests/test-setup-opencode.sh"
	"bash scripts/tests/test-pointer-sync.sh"
	"bash scripts/tests/test-devin.sh"
	"bash scripts/tests/test-new-space.sh"
	"bash scripts/tests/test-list-space.sh"
	"bash scripts/tests/test-active-space.sh"
	"bash scripts/tests/test-context.sh"
	"bash scripts/tests/test-loop-tick.sh"
	"bash scripts/tests/test-check-gitea-ratchet.sh"
	"bash scripts/tests/test-check-security-advisories.sh"
	"bash scripts/tests/test-check-product-notes.sh"
	"bash scripts/tests/test-spaces-seal.sh"
	"bash scripts/tests/test-spaces-extract.sh"
	"bash scripts/tests/test-spaces-hygiene.sh"
	"bash scripts/tests/test-sync-space.sh"
	"bash scripts/tests/test-sync-vault-cli.sh"
	"bash scripts/tests/test-sync-vault-pull.sh" # two machines: sync takes the remote first, stops on a conflict
	"bash scripts/tests/test-run-scheduled-addon.sh" # a scheduled addon runs only where the CMDB says, after admission
	"bash scripts/tests/test-systemd-user.sh"              # Linux/WSL background jobs: cron->OnCalendar, units, no-systemd message
	"bash scripts/tests/test-addon-schedule-systemd.sh"    # a scheduled add-on gets a systemd --user timer on Linux/WSL
	"bash scripts/tests/test-startup-sections.sh"          # add-ons reach the startup context through a finding or bin/startup-section, never by name
	"bash scripts/tests/test-loop-systemd.sh"              # the daily loop on Linux/WSL
	"bash scripts/tests/test-lan-systemd.sh"               # LAN git daemon + installer on Linux/WSL, WSL2 NAT line
	"bash scripts/tests/test-uninstall-background-jobs.sh" # uninstall removes every background job, on both OSes
	"bash scripts/tests/test-vault-space-egress.sh"  # sync refuses sealed-space metadata and personal export archives
	"bash scripts/tests/test-git-token.sh"                   # git gets a token header through the environment, and ssh remotes get no token
	"bash scripts/tests/test-post-commit-autopush.sh"         # auto-push skips linked worktrees unless opted in, and keeps the token out of argv
	"bash scripts/tests/shared-vault/test-sync-shared.sh"    # the shared-layer sync, checks, gitignore, promote and setup
	"bash scripts/tests/shared-vault/test-check-shared.sh"
	"bash scripts/tests/shared-vault/test-gitignore-shared.sh"
	"bash scripts/tests/shared-vault/test-promote.sh"
	"bash scripts/tests/shared-vault/test-setup-shared.sh"
	"bash scripts/tests/test-space-boundary.sh"
	"bash scripts/checks/check-space-boundary.sh"
)

# In CI mode, skip local-only checks and suppress verbose output
if [ "$CI_MODE" = true ]; then
	all_checks=(${public_checks[@]+"${public_checks[@]}"})
	# check-explainers spans both layers: themes are public framework, rendered
	# explainers are vault content. CI validates the shippable artifact, so scope
	# it to the public themes only (same philosophy as skipping the vault checks).
	for _i in "${!all_checks[@]}"; do
		if [ "${all_checks[_i]}" = "bash scripts/checks/check-explainers.sh" ]; then
			all_checks[_i]="EXPLAINERS_DIR=/nonexistent bash scripts/checks/check-explainers.sh"
		fi
	done
else
	all_checks=(${public_checks[@]+"${public_checks[@]}"} ${local_checks[@]+"${local_checks[@]}"})
fi

# User mode: the health of an install, not of the framework's source. The rest
# of the list tests the framework itself (tests with fixtures, negative cases,
# code and writing rules); on a user's machine a failure there says nothing
# about their install and reads as if it did. Names only, so each command stays
# listed once above; check-doctor.sh fails a name that matches no entry.
user_check_names=(
	check-version check-anchors check-skill-links check-agent-pointers check-installed-pointers
	check-addons check-onboarding check-events check-vault-content
	check-vault-private check-agentbrain-shared check-vault-hygiene
	check-space-boundary check-project-status-enum check-decisions
	check-spec-version check-product-notes check-preference-scopes
	check-learnings-structure check-shorthand check-brain-review check-pi-lens
)
if [ "$USER_MODE" = true ]; then
	user_checks=()
	for _c in ${public_checks[@]+"${public_checks[@]}"} ${local_checks[@]+"${local_checks[@]}"}; do
		_n="$(basename -- "$(echo "$_c" | awk '{print $2}')" .sh)"
		case " ${user_check_names[*]} " in *" $_n "*) user_checks+=("$_c") ;; esac
	done
	all_checks=(${user_checks[@]+"${user_checks[@]}"})
	FAST=false  # the fast filter drops vault checks; those are the user's
fi

# Fast mode: a quick pre-push gate. Keep the cheap, high-signal structural and
# privacy checks; skip the slow ones (TypeScript pi-extension checks, the test
# suites, and shellcheck below). Full validation still runs in release-check,
# deploy, and CI. Goal: the safe path is also the fast path.
if [ "$FAST" = true ] && [ "$USER_MODE" != true ]; then
	fast_checks=()
	for _c in ${all_checks[@]+"${all_checks[@]}"}; do
		_n="$(basename -- "$(echo "$_c" | awk '{print $2}')" .sh)"
		case "$_n" in
		# Slow test suites + TypeScript pi-extension checks.
		check-pi-extension-types|test-pi-extensions|test-addons|test-validate-note-id|test-new-note|test-queue|test-loop-tick) continue ;;
		# Vault/runtime-data scans — about knowledge content, not the framework
		# code being pushed; they belong in the full doctor, not a code pre-push.
		check-events|check-links|check-brain-review|check-vault-content|check-vault-private|check-agentbrain-shared|check-learnings-structure|check-explainers) continue ;;
		# They validate this machine's installed agent config (skill links,
		# client pointers), not the code being pushed, so a push must not depend on
		# the machine state. The full doctor (release check, deploy) and the
		# session-start context still run them.
		check-skill-links|check-installed-pointers) continue ;;
		esac
		fast_checks+=("$_c")
	done
	all_checks=(${fast_checks[@]+"${fast_checks[@]}"})
fi

if [ "$LIST_ONLY" = true ]; then
	printf '%s\n' ${all_checks[@]+"${all_checks[@]}"}
	exit 0
fi

# A release carries the user checks, not the framework's own gates: no
# scripts/tests/ and only the checks an install calls. The full doctor needs
# the source checkout; say so instead of failing on every missing file.
if [ "$USER_MODE" != true ] && [ ! -d scripts/tests ]; then
	echo "doctor: this is an installed release; the full doctor runs in the agentBrain source." >&2
	echo "  Check this install with: brain doctor   (doctor.sh --user)" >&2
	exit 2
fi

# ── Run ──────────────────────────────────────

if [ "$SUMMARY" = true ]; then
	printf 'agentBrain doctor (summary)\n'
	doctor_context
	printf '============================\n'
else
	printf 'agentBrain doctor\n'
	doctor_context
	printf '=================\n'
fi

passed=0
failed=0
failed_names=()
# A check that exits 77 measured nothing (no vault in this checkout). Counted
# apart: calling it a pass is the false green this exists to remove, and
# calling it a failure would break a consumer install before setup has run.
unmeasured=0
unmeasured_names=()

for check in ${all_checks[@]+"${all_checks[@]}"}; do
	short_name="$(basename -- "$(echo "$check" | awk '{print $2}')" .sh)"
	# A check must leave this checkout as it found it: no commit, no staged
	# file, no config write. `git -C ""` addresses the cwd, so one empty
	# variable in a test fixture is enough to do all three, silently.
	snap="$(repo_snapshot)"
	# A check finds its checkout by its own location. It must not inherit the
	# caller's idea of where the brain is: setup.sh exports VAULT to its
	# children, a shell may export AGENTBRAIN_DIR, and either one would make
	# fixture tests look at the real checkout instead of their fixture.
	# AGENTBRAIN_HOME stays: it is the sandbox flag the release gate relies on.
	# stdin is /dev/null: a check never prompts. Under the installer, which
	# hands its children /dev/tty, a prompt would otherwise wait for Enter.
	# GIT_CEILING_DIRECTORIES: a checkout can sit inside another repository
	# (a release sandbox inside the factory, a consumer's ~/Developer that is
	# itself a repo). Git would climb into it and read its ignores. The ceiling
	# is the checkout's parent; the vault beside it is reached by path, not by
	# climbing, so it is unaffected.
	if output="$(env -u VAULT -u AGENTBRAIN_DIR -u AGENTBRAIN_VAULT -u AGENTBRAIN_VAULT_DIR -u AGENTBRAIN_LOCAL_DIR -u BRAIN_DIR -u BRAIN_ALIAS GIT_CEILING_DIRECTORIES="${GIT_CEILING_DIRECTORIES:-$(dirname "$ROOT_DIR")}" "$BASH" -c "$check" 2>&1 </dev/null)"; then rc=0; else rc=$?; fi
	# NOTHING MAY COME BETWEEN THE LINE ABOVE AND ITS rc=$?. In the else branch
	# $? is the status of the command substitution the `if` just tested; one
	# echo, counter or debug line in between and it becomes the status of THAT
	# command instead. The doctor would then report a plausible-looking number
	# about something else entirely, with nothing in the line to warn you. Same
	# shape as `cmd | tail; echo $?`, which reports tail. Collapsing every
	# non-zero to 1 would hide exit 77 (see vault_required in
	# scripts/lib/vault.sh).
	touched=""
	snap_rc=0
	snap_note=""
	# Three outcomes, so not `if ! touched=...`: under set -e a plain
	# assignment from a failing command aborts the run, and `|| snap_rc=$?`
	# is what keeps the status readable here.
	snap_note="$(repo_snapshot_diff "$snap" 2>&1)" || snap_rc=$?
	if [ "$snap_rc" -eq 1 ]; then
		# This checkout's own HEAD, index or config moved: the check did it.
		# $touched is what stops the run further down.
		rc=1
		touched="$snap_note"
		output="${output}"$'\n'"${short_name}: ${snap_note}"
	elif [ "$snap_rc" -eq 2 ]; then
		# A sibling worktree or another session wrote the shared config while
		# this check ran. Print it, leave $touched empty, keep going: stopping
		# here would make every doctor run a race against whoever else is
		# working, and the check that gets named is the one that happened to be
		# running, not the one that wrote. Note: so --summary shows it too.
		output="${output}"$'\n'"Note: ${short_name}: ${snap_note}"
	fi
	if [ "$SUMMARY" = true ]; then
		printf '▶ %-30s' "$short_name"
		if [ "$rc" -eq 0 ]; then
			printf ' ✅\n'
			passed=$((passed + 1))
		elif [ "$rc" -eq 77 ]; then
			printf ' ·  not measured\n'
			unmeasured=$((unmeasured + 1))
			unmeasured_names+=("$short_name")
		else
			printf ' ❌\n'
			failed=$((failed + 1))
			failed_names+=("$short_name")
			# The reason, always, and how to open the check by hand. A filter on
			# "failed|Error" alone prints nothing for a test whose last words have
			# another shape, and a red cross without a reason is hard to act on.
			# -A3: a reason often continues on the next lines ("Missing README.md in:"
			# followed by the list). Keep those, or the reason arrives cut off.
			# `|| true` on both: a check that fails without any keyword in its output
			# (check-onboarding lists template files, test-report-stale prints its own
			# tally) leaves the first grep empty, the second grep then exits 1 on empty
			# input, and under pipefail the assignment fails and set -e ends the doctor
			# in silence, exactly where the reason should have been. Some greps
			# (ugrep) exit 0 there; BSD and GNU grep do not.
			reason="$(echo "$output" | grep -A3 -E '(✗|FAIL|failed|Error|FATAL|touched the checkout|was:|now:)' | grep -vE '^--$' | tail -12 || true)"
			[ -n "$reason" ] || reason="$(echo "$output" | grep -vE '^[[:space:]]*$' | tail -8 || true)"
			printf '%s\n' "$reason" | sed 's/^/   │ /'
			printf '   └ open: %s\n' "$check"
		fi
	else
		printf '\n▶ %s\n' "$check"
		if [ "$rc" -eq 77 ]; then
			unmeasured=$((unmeasured + 1))
			unmeasured_names+=("$short_name")
			printf '%s\n' "$output"
		elif [ "$rc" -eq 0 ]; then
			passed=$((passed + 1))
			if [ "$VERBOSE" = false ] && [ "$short_name" = "check-path-naming" ]; then
				echo "$output" | grep -E '(passed|failed|Note:|Warning|active local|Public legacy)' || true
			else
				echo "$output"
			fi
		else
			failed=$((failed + 1))
			failed_names+=("$short_name")
			echo "$output"
		fi
	fi
	if [ -n "$touched" ]; then
		echo "doctor: stopping here. '$short_name' changed this checkout; later checks would run on a repository it altered." >&2
		break
	fi
done

# ── Add-on status (informational, never fails the doctor) ──
if [ "$VERBOSE" = true ] && [ -d system/addons ]; then
	echo
	echo "Add-ons (informational — run 'bash scripts/addons.sh check' for health):"
	bash scripts/addons.sh status || true
fi

# ── Source checks: syntax, shellcheck, unreachable code ──
# They check the framework's source, not an install: skipped in --user.
if [ "$USER_MODE" != true ]; then
# ── Bash syntax ──────────────────────────────

printf '\n▶ bash syntax'
# Parsed by the bash running the doctor ($BASH). A file that does not parse is
# counted as a failed check, so the summary below still reports every other one.
syntax_files=()
syntax_bad=()
for file in scripts/*.sh system/pi-config/setup/*.sh .githooks/pre-commit; do
	[[ -f "$file" ]] || continue
	syntax_files+=("$file")
	"$BASH" -n "$file" || syntax_bad+=("$file")
done
if [ "${#syntax_bad[@]}" -gt 0 ]; then
	printf '\nBash syntax FAILED under bash %s: %s\n' "$BASH_VERSION" "${syntax_bad[*]}"
	failed=$((failed + 1))
	failed_names+=("bash-syntax")
elif [ "$SUMMARY" = true ]; then
	printf ' ✅ (%d files)\n' "${#syntax_files[@]}"
else
	printf '\nBash syntax passed.\n'
fi

# ── ShellCheck ───────────────────────────────
# Slowest single step; skipped in --fast (runs in full doctor / release-check / CI).
if [ "$FAST" = true ]; then
	printf '\n▶ shellcheck (skipped in --fast)\n'
elif command -v shellcheck >/dev/null 2>&1 \
	|| { [ -x /opt/homebrew/bin/shellcheck ] && PATH="/opt/homebrew/bin:$PATH" && export PATH; } \
	|| { [ -x /usr/local/bin/shellcheck ] && PATH="/usr/local/bin:$PATH" && export PATH; }; then
	printf '\n▶ shellcheck\n'
	# Wrap so a shellcheck failure does NOT abort the doctor before later sections
	# (selftest, summary) run. Aligns with the rest of the doctor's per-check pattern.
	# -x: follow source= directives — the sourced lib files are analyzed in
	# context instead of every `. source` degrading to a SC1091 info finding.
	# -S warning: the same set on every shellcheck version; info and style findings
	# differ between the 0.9 on CI runners and the 0.11 on a workstation.
	if shellcheck_out="$(shellcheck -x -S warning scripts/*.sh system/pi-config/setup/*.sh .githooks/* 2>&1)"; then
		if [ "$SUMMARY" = true ]; then
			printf ' ✅\n'
		else
			printf 'ShellCheck passed.\n'
		fi
		passed=$((passed + 1))
	else
		if [ "$SUMMARY" = true ]; then
			printf ' ❌\n'
			printf '%s\n' "$shellcheck_out" | grep -E '^(In |\s*\^|SC[0-9]+)' | head -10 | sed 's/^/   /'
		else
			printf '%s\n' "$shellcheck_out"
			printf 'ShellCheck FAILED.\n'
		fi
		failed=$((failed + 1))
		failed_names+=("shellcheck")
	fi
else
	printf '\n▶ shellcheck\n'
	if [ "$CI_MODE" = true ]; then
		echo "ShellCheck not found in CI — this should not happen."
		exit 1
	fi
	printf 'ShellCheck not installed; skipped locally. CI installs and runs it.\n'
fi

# ── Unreachable code (SC2317) ────────────────
# Its own pass, over every shell file in the repo, because the block above
# covers three globs and hooks such as .githooks/commit-msg sit outside them.
# Code below the last `exit` never runs and says nothing: a hook that passes is
# silent, and so is one that never runs. shellcheck reports it as SC2317 at
# severity `info`, and the pass above filters that out.
#
# `--include` restricts shellcheck to the listed codes, so this cannot be
# folded into the call above without discarding every other check. The tree
# carries no findings, so this is a gate and not a ratchet.
if [ "$FAST" != true ] && command -v shellcheck >/dev/null 2>&1; then
	printf '\n▶ unreachable code\n'
	# release-check runs this doctor inside an unpacked zip, which is not a git
	# repository. There `git ls-files` fails, the list is empty, and the step
	# would pass with a green tick under a "fatal:" line. A file walk is the
	# fallback, and the count is printed so an empty scan cannot look like a
	# clean one.
	sc_files="$(git ls-files 2>/dev/null | grep -E '\.sh$|^\.githooks/' || true)"
	if [ -z "$sc_files" ]; then
		sc_files="$(find . \( -name .git -o -name node_modules -o -name local \) -prune -o -type f \( -name '*.sh' -o -path './.githooks/*' \) -print 2>/dev/null | sed 's|^\./||' || true)"
	fi
	sc_count="$(printf '%s\n' "$sc_files" | grep -c . || true)"
	if [ -z "$sc_files" ]; then
		unreach_out="no shell files found"
	else
		unreach_out="$(printf '%s\n' "$sc_files" | xargs shellcheck --include=SC2317 -S info -f gcc 2>/dev/null || true)"
	fi
	if [ -z "$unreach_out" ]; then
		if [ "$SUMMARY" = true ]; then printf ' ✅ (%s files)\n' "$sc_count"; else printf 'No unreachable code (%s files).\n' "$sc_count"; fi
		passed=$((passed + 1))
	else
		if [ "$SUMMARY" = true ]; then printf ' ❌\n'; fi
		printf '%s\n' "$unreach_out" | head -20 | sed 's/^/   /'
		printf 'Unreachable code FAILED: a command after the last exit never runs.\n'
		failed=$((failed + 1))
		failed_names+=("unreachable")
	fi
fi

fi # USER_MODE

# ── Selftest (opt-in: --with-selftest / --all) ─────────────────
# Doctor verifies framework correctness; selftest verifies per-agent integration.
# Kept separate because selftest depends on agent installs (Claude, Pi, Copilot,
# Gemini) which are user-specific and not relevant for CI framework health.

if [ "$WITH_SELFTEST" = true ]; then
	printf '\n▶ selftest (agent-agnostic integration)\n'
	if [ "$SUMMARY" = true ]; then
		if selftest_out="$(bash scripts/selftest.sh 2>&1)"; then
			# Parse the summary line: "  locale: X   passed: Y   failed: Z   warnings: W"
			summary_line="$(printf '%s\n' "$selftest_out" | grep -E 'passed:.*failed:.*warnings:' | tail -1)"
			printf '  %s\n' "${summary_line# }"
			passed=$((passed + 1))
		else
			printf '  ❌\n'
			printf '%s\n' "$selftest_out" | tail -20 | sed 's/^/   /'
			failed=$((failed + 1))
			failed_names+=("selftest")
		fi
	else
		if bash scripts/selftest.sh; then
			passed=$((passed + 1))
		else
			failed=$((failed + 1))
			failed_names+=("selftest")
		fi
	fi
fi

# ── Result ───────────────────────────────────

total=$((passed + failed + unmeasured))
printf '\n'
if [ "$unmeasured" -gt 0 ]; then
	printf 'Not measured (%d): %s\n' "$unmeasured" "${unmeasured_names[*]}"
	printf '  -> no vault in this checkout; run scripts/setup/setup.sh to measure them.\n'
fi
if [ "$failed" -gt 0 ]; then
	printf 'Doctor FAILED. %d/%d checks passed.\n' "$passed" "$total"
	printf 'Failed: %s\n' "${failed_names[*]}"
	exit 1
else
	printf 'Doctor passed. agentBrain is healthy. (%d checks)\n' "$total"
fi

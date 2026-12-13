#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# agent-dirs.sh — the one place that says where each agent keeps its config.
#
# Every script that reaches an agent's config directory (~/.claude, ~/.pi/agent,
# ~/.copilot, ~/.gemini, ~/.codex) resolves it here. Nothing else spells those
# paths: check-agent-dirs.sh fails the doctor on a literal elsewhere.
#
# Two layers, in this order:
#   1. The agent's own override, when the agent documents one. Claude Code reads
#      CLAUDE_CONFIG_DIR; Pi reads PI_CONFIG_DIR (the name this repo has always
#      honoured for Pi). A user who moved an agent's config told that agent, and
#      agentBrain must look where the agent looks.
#   2. The install base, AGENTBRAIN_HOME (default $HOME). The release sandbox and
#      the tests point it at a throwaway directory so nothing touches the real
#      machine; scripts/tools/sandbox-run.sh also sets the agent overrides to
#      sandbox paths, so layer 1 cannot leak a sandbox run into real config.
#
# Usage:  . "$ROOT/scripts/lib/agent-dirs.sh"
#         SETTINGS="$(claude_settings_file)"
# Pure functions, no globals set, bash 3.2 safe.
# shellcheck disable=SC2148  # sourced library

agent_home() { printf '%s' "${AGENTBRAIN_HOME:-$HOME}"; }

# ── Claude Code ────────────────────────────────────────────────
claude_config_dir()    { printf '%s' "${CLAUDE_CONFIG_DIR:-$(agent_home)/.claude}"; }
claude_settings_file() { printf '%s/settings.json' "$(claude_config_dir)"; }
claude_rules_file()    { printf '%s/CLAUDE.md' "$(claude_config_dir)"; }
claude_projects_dir()  { printf '%s/projects' "$(claude_config_dir)"; }
claude_skills_dir()    { printf '%s/skills' "$(claude_config_dir)"; }
claude_commands_dir()  { printf '%s/commands' "$(claude_config_dir)"; }

# ── Pi ─────────────────────────────────────────────────────────
# Pi's config root is ~/.pi/agent; PI_CONFIG_DIR replaces that whole root.
pi_agent_dir()  { printf '%s' "${PI_CONFIG_DIR:-$(agent_home)/.pi/agent}"; }
pi_skills_dir() { printf '%s/skills' "$(pi_agent_dir)"; }
pi_extensions_dir() { printf '%s/extensions' "$(pi_agent_dir)"; }
pi_sessions_dir()   { printf '%s/sessions' "$(pi_agent_dir)"; }

# ── Copilot CLI ────────────────────────────────────────────────
copilot_dir()               { printf '%s/.copilot' "$(agent_home)"; }
copilot_skills_dir()        { printf '%s/skills' "$(copilot_dir)"; }
copilot_instructions_file() { printf '%s/copilot-instructions.md' "$(copilot_dir)"; }

# ── Gemini CLI ─────────────────────────────────────────────────
gemini_dir()        { printf '%s/.gemini' "$(agent_home)"; }
gemini_rules_file() { printf '%s/GEMINI.md' "$(gemini_dir)"; }

# ── Codex CLI ──────────────────────────────────────────────────
codex_dir() { printf '%s/.codex' "$(agent_home)"; }

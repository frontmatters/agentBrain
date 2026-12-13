---
id: agentbrain-mcp
name: agentBrain MCP server
version: 0.3.0
author: frontmatters
kind: framework
install: bash system/addons/agentbrain-mcp/install.sh
command: bun
privacy: local
install_method: self
test: bun test
support:
  claude: full
  claude-desktop: full
  cursor: full
  devin: full
  pi: full
  gemini: full
  kiro: full
  hermes: rules
  abh: unknown
outputs:
  - vault/learnings/*.md
  - vault/projects/*/*.md
---

# agentBrain MCP server (add-on)

A direct-file MCP server over this brain. Lets MCP-capable agents that lack a global
skills directory — Cursor, Devin Desktop — natively search/read the brain and save learnings
and project notes into `vault/`.

- **Run** (stdio): `bun system/addons/agentbrain-mcp/src/server.ts`
- **Register** into detected clients: `bash system/addons/agentbrain-mcp/install.sh` (`--uninstall` reverses).
- **Tools**: `brain_search`, `brain_semantic_search`, `brain_read`, `brain_recent`, `brain_rules`,
  `brain_save_learning`, `brain_project_update`, `brain_status`, `brain_findings_list`.
- **Brain root**: `AGENTBRAIN_DIR` env, else the `~/agentBrain` alias (so `brain use` flips it).

Privacy `local`: most tools here only read/write brain files, nothing sent externally. The
exception is `brain_semantic_search`, which sends the query text to the `semantic-index`
embed host (loopback by default, or an own host explicitly trusted in
`vault/config/trusted-endpoints.json`), never anywhere else. Writes are confined to
`vault/` with kebab filenames, full frontmatter and a UUID5 id.

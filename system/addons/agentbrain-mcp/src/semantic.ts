import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import { join } from "node:path";
import { brainRoot, vaultDir } from "./brain";

const CLI = join("semantic-index", "src", "cli.ts");

/** Where the semantic-index CLI is, or null when the add-on is not installed.
 *  The same two roots and order as scripts/lib/addons-path.sh: the state copy
 *  (<vault>/addons, where addons.sh installs a registry add-on) wins over the
 *  bundled one (system/addons). ADDONS_STATE and ADDONS_REGISTRY override them
 *  as they do there. */
export function semanticCli(): string | null {
  const state = process.env.ADDONS_STATE || join(vaultDir(), "addons");
  const registry = process.env.ADDONS_REGISTRY || join(brainRoot(), "system", "addons");
  for (const root of [state, registry]) {
    const cli = join(root, CLI);
    if (existsSync(cli)) return cli;
  }
  return null;
}

/** Delegates to the semantic-index CLI, so scoping (active space only) and the
 *  trusted-host guard live in one place. The session env (AGENTBRAIN_CONTEXT) passes through. */
export function semanticSearch(query: string, limit = 10): Promise<string> {
  const cli = semanticCli();
  if (!cli) {
    return Promise.resolve(JSON.stringify({
      error: "semantic-index is not installed (bash scripts/addons.sh install semantic-index)",
    }));
  }
  return new Promise((resolve) => {
    const p = spawn("bun", [cli, "search", "--json", "--k", String(limit), query], { env: process.env });
    let out = "", err = "";
    p.stdout.on("data", (d) => { out += d; });
    p.stderr.on("data", (d) => { err += d; });
    p.on("error", (e) => resolve(JSON.stringify({ error: `semantic-index not runnable: ${e.message}` })));
    p.on("close", (code) => resolve(code === 0 ? out : JSON.stringify({ error: err.trim() || `semantic-index exited ${code}` })));
  });
}

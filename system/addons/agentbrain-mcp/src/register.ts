import { readFile } from "node:fs/promises";
import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

import { agentHome, detected, entryFor, parseConfig, targets, writeConfig, type ClientTarget } from "@agentbrain/lib/mcp-clients";
export { agentHome, detected, targets, type ClientTarget };

const SERVER_NAME = "agentbrain";

function serverEntry(brainAlias: string) {
  return { command: "bun", args: [join(brainAlias, "system/addons/agentbrain-mcp/src/server.ts")] };
}

async function loadJson(p: string): Promise<any> {
  if (!existsSync(p)) return {};
  const raw = await readFile(p, "utf8");
  try { return parseConfig(raw); } catch {
    throw new Error(`${p}: malformed JSON — refusing to overwrite (it may hold other MCP servers). Fix or delete the file, then retry.`);
  }
}

// Idempotent: set mcpServers.agentbrain, preserving any other servers.
export async function register(t: ClientTarget, brainAlias: string): Promise<void> {
  const cfg = await loadJson(t.configPath);
  cfg.mcpServers ??= {};
  cfg.mcpServers[SERVER_NAME] = entryFor(t, serverEntry(brainAlias));
  await writeConfig(t, cfg);
}

// Remove only our entry; leave the rest untouched. Returns true iff it removed something.
export async function unregister(t: ClientTarget): Promise<boolean> {
  if (!existsSync(t.configPath)) return false;
  const cfg = await loadJson(t.configPath);
  if (cfg.mcpServers && SERVER_NAME in cfg.mcpServers) {
    delete cfg.mcpServers[SERVER_NAME];
    await writeConfig(t, cfg);
    return true;
  }
  return false;
}

if (import.meta.main) {
  const brainAlias = process.env.BRAIN_ALIAS ?? join(homedir(), "agentBrain");
  const uninstall = process.argv.includes("--uninstall");
  let hadError = false;
  for (const t of targets(agentHome(), uninstall)) {
    if (!detected(t)) { console.log(`skip ${t.id}: not detected`); continue; }
    try {
      if (uninstall) {
        const removed = await unregister(t);
        console.log(removed ? `unregistered ${t.id} (${t.configPath})` : `nothing to unregister for ${t.id}`);
      } else {
        await register(t, brainAlias);
        console.log(`registered ${t.id} -> ${t.configPath}`);
      }
    } catch (e) {
      hadError = true;
      console.error(`error processing ${t.id}: ${(e as Error).message}`);
    }
  }
  if (hadError) process.exit(1);
}

import "./setup";
import test from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { vaultFreeEnv } from "./hermetic";

const root = mkdtempSync(join(tmpdir(), "ab-mcp-server-"));
mkdirSync(join(root, "local", "learnings"), { recursive: true });
writeFileSync(join(root, "local", "learnings", "x.md"), "---\ntitle: X\n---\n\nfindme content\n");

const serverPath = join(import.meta.dir, "..", "server.ts");

// Speak just enough MCP over stdio: initialize -> tools/list, collect the responses.
function talk(messages: object[], timeoutMs = 8000): Promise<string> {
  return new Promise((resolve, reject) => {
    const p = spawn("bun", [serverPath], { env: vaultFreeEnv({ AGENTBRAIN_DIR: root }) });
    let out = "";
    const timer = setTimeout(() => { p.kill(); resolve(out); }, timeoutMs);
    p.stdout.on("data", (d) => { out += d.toString(); });
    p.on("error", reject);
    p.on("close", () => { clearTimeout(timer); resolve(out); });
    for (const m of messages) p.stdin.write(JSON.stringify(m) + "\n");
  });
}

test("server lists the brain_* tools after initialize", { timeout: 15000 }, async () => {
  const out = await talk([
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "test", version: "0" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/list", params: {} },
  ]);
  assert.match(out, /brain_search/);
  assert.match(out, /brain_save_learning/);
  assert.match(out, /brain_findings_list/);
});

test("brain_search description tells the caller to enrich with synonyms", async () => {
  const src = readFileSync(new URL("../server.ts", import.meta.url), "utf8");
  assert.match(
    src,
    /synonym|domain term/i,
    "the brain_search tool description must advertise query enrichment (layer C)",
  );
});

test("brain_read records an access bump in the sidecar", { timeout: 15000 }, async () => {
  await talk([
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "test", version: "0" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "brain_read", arguments: { path: "local/learnings/x.md" } } },
  ]);
  const idx = JSON.parse(readFileSync(join(root, "local", ".access-index.json"), "utf8"));
  assert.ok(idx["local/learnings/x.md"], "brain_read bumped the access index");
  assert.equal(idx["local/learnings/x.md"].count, 1);
});

test("brain_read via the server records the canonical key search will look up", { timeout: 15000 }, async () => {
  await talk([
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "test", version: "0" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/call", params: { name: "brain_read", arguments: { path: "./local/learnings/x.md" } } },
  ]);
  const idx = JSON.parse(readFileSync(join(root, "local", ".access-index.json"), "utf8"));
  assert.ok(idx["local/learnings/x.md"], "canonical key present for a non-canonical read path");
});

test("server lists brain_semantic_search", { timeout: 15000 }, async () => {
  const out = await talk([
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "test", version: "0" } } },
    { jsonrpc: "2.0", method: "notifications/initialized" },
    { jsonrpc: "2.0", id: 2, method: "tools/list", params: {} },
  ]);
  assert.match(out, /brain_semantic_search/);
});

test("the server announces the add-on version from manifest.md", { timeout: 15000 }, async () => {
  const manifest = readFileSync(join(import.meta.dir, "..", "..", "manifest.md"), "utf8");
  const version = manifest.match(/^version:\s*(\S+)/m)?.[1];
  assert.ok(version, "manifest.md has a version");
  const pkg = JSON.parse(readFileSync(join(import.meta.dir, "..", "..", "package.json"), "utf8"));
  assert.equal(pkg.version, version, "package.json version follows manifest.md");
  const out = await talk([
    { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "test", version: "0" } } },
  ]);
  const init = out.split("\n").filter(Boolean).map((l) => JSON.parse(l)).find((m) => m.id === 1);
  assert.equal(init?.result?.serverInfo?.version, version);
});

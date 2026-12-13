import "./setup";
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync, readdirSync, existsSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { isolateVaultEnv, vaultFreeEnv, VAULT_ENV } from "./hermetic";

// vaultDir() prefers AGENTBRAIN_VAULT (then _VAULT_DIR, _LOCAL_DIR) over the
// brain root, which is right for users but meant that a suite run from a shell with
// AGENTBRAIN_VAULT exported wrote its fixture notes into that real vault. These
// tests point the variable at a sentinel and prove nothing lands there.

const ADDON_DIR = join(import.meta.dir, "..", "..");
const REPO_ROOT = join(ADDON_DIR, "..", "..", "..");

function tempBrain(prefix: string): string {
  const root = mkdtempSync(join(tmpdir(), prefix));
  writeFileSync(join(root, "brain.json"), JSON.stringify({ namespace: "e37d107c-934a-4626-806e-8da1b442c8e4" }));
  return root;
}

test("isolateVaultEnv keeps the write paths in the temp brain and restores the env", async () => {
  const sentinel = mkdtempSync(join(tmpdir(), "ab-mcp-sentinel-"));
  const root = tempBrain("ab-mcp-hermetic-");
  const savedDir = process.env.AGENTBRAIN_DIR;
  process.env.AGENTBRAIN_VAULT = sentinel;
  const restore = isolateVaultEnv();
  try {
    for (const k of VAULT_ENV) assert.equal(process.env[k], undefined, k);
    process.env.AGENTBRAIN_DIR = root;
    const { saveLearning, projectUpdate } = await import("../write");
    const a = await saveLearning("Hermetic Finding", "body", []);
    const b = await projectUpdate("Hermetic Project", undefined, "overview");
    assert.ok(existsSync(join(root, a)), a);
    assert.ok(existsSync(join(root, b)), b);
    assert.deepEqual(readdirSync(sentinel), []);
    restore();
    assert.equal(process.env.AGENTBRAIN_VAULT, sentinel);
  } finally {
    delete process.env.AGENTBRAIN_VAULT;
    if (savedDir === undefined) delete process.env.AGENTBRAIN_DIR;
    else process.env.AGENTBRAIN_DIR = savedDir;
  }
});

// Runs `bun test <files>` in a child with AGENTBRAIN_VAULT set to a fresh sentinel
// and returns the sentinel's contents plus the child's exit code and output.
function childRun(cwd: string, files: string[]) {
  const sentinel = mkdtempSync(join(tmpdir(), "ab-mcp-sentinel-"));
  const env = vaultFreeEnv({ AGENTBRAIN_VAULT: sentinel });
  const r = Bun.spawnSync([process.execPath, "test", ...files], { cwd, env, stdout: "pipe", stderr: "pipe" });
  return { left: readdirSync(sentinel), code: r.exitCode, out: r.stdout.toString() + r.stderr.toString() };
}

test("the write suite run with AGENTBRAIN_VAULT exported leaves that vault untouched", () => {
  // From the add-on dir, the way scripts/addons.sh runs the suite (bunfig.toml preload).
  const r = childRun(ADDON_DIR, ["src/tests/write.test.ts"]);
  assert.deepEqual(r.left, [], r.out);
  assert.equal(r.code, 0, r.out);
});

// server.test.ts makes the child take about 30s, past the default 5s per test.
test("vault isolation holds when test files share one process started from the repo root", { timeout: 120_000 }, () => {
  // bunfig.toml is only read from the cwd, so this run has no preload: each test
  // file clears the vault env through its own `import "./setup"`. Several files in
  // ONE process is the case that broke when setup.ts restored the env in afterAll:
  // the hook belonged to the first file and handed the vault back to the rest.
  const rel = "system/addons/agentbrain-mcp/src/tests";
  const files = ["write.test.ts", "access.test.ts", "vault-dir.test.ts", "server.test.ts"];
  const r = childRun(REPO_ROOT, files.map((f) => `${rel}/${f}`));
  assert.deepEqual(r.left, [], r.out);
  assert.equal(r.code, 0, r.out);
});

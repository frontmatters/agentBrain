import "./setup";
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, chmodSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

// semanticSearch() resolves brainRoot() lazily, on every call — so AGENTBRAIN_DIR just
// needs to be set before each call, no re-import needed (see brain.ts's module comment).
// The add-on roots come from the temp brain only, never from the caller's shell.
delete process.env.ADDONS_STATE;
delete process.env.ADDONS_REGISTRY;
function freshRoot(): string {
  const root = mkdtempSync(join(tmpdir(), "ab-mcp-semantic-"));
  mkdirSync(join(root, "system", "addons", "semantic-index", "src"), { recursive: true });
  return root;
}

function writeStub(root: string, body: string) {
  const cli = join(root, "system", "addons", "semantic-index", "src", "cli.ts");
  writeFileSync(cli, body);
  chmodSync(cli, 0o755);
}

test("exit 0: resolves the CLI's stdout verbatim, with query as one argv element", async () => {
  const root = freshRoot();
  writeStub(root, "console.log(JSON.stringify(process.argv.slice(2)));\n");
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    const query = "-1 offset bug";
    const result = await semanticSearch(query, 7);
    const argv = JSON.parse(result.trim());
    assert.deepEqual(argv, ["search", "--json", "--k", "7", query]);
    assert.ok(argv.includes("search"));
    assert.ok(argv.includes("--json"));
    assert.ok(argv.includes("--k"));
    assert.ok(argv.includes("7"));
    // the query, with its spaces and leading dash, must survive as ONE element
    assert.equal(argv.filter((a: string) => a.includes("offset")).length, 1);
    assert.equal(argv[argv.length - 1], query);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("non-zero exit with stderr text resolves {error: <stderr>}", async () => {
  const root = freshRoot();
  writeStub(root, 'process.stderr.write("boom: something failed");\nprocess.exit(1);\n');
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    const result = await semanticSearch("q", 3);
    assert.deepEqual(JSON.parse(result), { error: "boom: something failed" });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("non-zero exit with empty stderr resolves {error: 'semantic-index exited <code>'}", async () => {
  const root = freshRoot();
  writeStub(root, "process.exit(2);\n");
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    const result = await semanticSearch("q", 3);
    assert.deepEqual(JSON.parse(result), { error: "semantic-index exited 2" });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("spawn failure resolves {error: 'semantic-index not runnable: ...'}", async () => {
  const root = freshRoot();
  writeStub(root, "process.exit(0);\n");
  process.env.AGENTBRAIN_DIR = root;
  const originalPath = process.env.PATH;
  // A PATH with no 'bun' on it makes the spawn itself fail (ENOENT), deterministically —
  // no stub needed, since bun is never found to run it.
  const emptyPathDir = mkdtempSync(join(tmpdir(), "ab-mcp-empty-path-"));
  process.env.PATH = emptyPathDir;
  try {
    const { semanticSearch } = await import("../semantic");
    const result = await semanticSearch("q", 3);
    const parsed = JSON.parse(result);
    assert.ok(
      parsed.error.startsWith("semantic-index not runnable"),
      `expected a "semantic-index not runnable" prefix, got ${JSON.stringify(parsed)}`,
    );
  } finally {
    process.env.PATH = originalPath;
    rmSync(root, { recursive: true, force: true });
    rmSync(emptyPathDir, { recursive: true, force: true });
  }
});

test("the installed copy under <vault>/addons wins over the bundled one", async () => {
  const root = freshRoot();
  writeStub(root, 'console.log("bundled");\n');
  const stateCli = join(root, "vault", "addons", "semantic-index", "src");
  mkdirSync(stateCli, { recursive: true });
  writeFileSync(join(stateCli, "cli.ts"), 'console.log("installed");\n');
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    assert.equal((await semanticSearch("q", 1)).trim(), "installed");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("a registry install with no bundled copy is found under <vault>/addons", async () => {
  const root = mkdtempSync(join(tmpdir(), "ab-mcp-semantic-"));
  const stateCli = join(root, "vault", "addons", "semantic-index", "src");
  mkdirSync(stateCli, { recursive: true });
  writeFileSync(join(stateCli, "cli.ts"), 'console.log("installed");\n');
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    assert.equal((await semanticSearch("q", 1)).trim(), "installed");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("not installed anywhere resolves {error} naming the install command", async () => {
  const root = mkdtempSync(join(tmpdir(), "ab-mcp-semantic-"));
  process.env.AGENTBRAIN_DIR = root;
  try {
    const { semanticSearch } = await import("../semantic");
    const parsed = JSON.parse(await semanticSearch("q", 1));
    assert.match(parsed.error, /not installed.*addons\.sh install semantic-index/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

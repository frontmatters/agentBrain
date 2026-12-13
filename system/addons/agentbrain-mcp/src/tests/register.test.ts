import "./setup";
import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const home = mkdtempSync(join(tmpdir(), "ab-mcp-home-"));
mkdirSync(join(home, ".cursor"), { recursive: true });           // Cursor "detected"
// Devin config dir intentionally absent -> not detected.

test("targets() builds per-client config paths under the given home", async () => {
  const { targets } = await import("../register");
  const t = targets(home);
  const cursor = t.find((x) => x.id === "cursor")!;
  assert.equal(cursor.configPath, join(home, ".cursor", "mcp.json"));
  const devin = t.find((x) => x.id === "devin")!;
  assert.equal(devin.configPath, join(home, ".config", "devin", "mcp_config.json"));
  assert.equal(t.some((x) => x.id === "windsurf-legacy"), false);
  const legacy = targets(home, true).find((x) => x.id === "windsurf-legacy")!;
  assert.equal(legacy.configPath, join(home, ".codeium", "windsurf", "mcp_config.json"));
});

test("detected() is true only when the client config dir exists", async () => {
  const { targets, detected } = await import("../register");
  const t = targets(home);
  assert.equal(detected(t.find((x) => x.id === "cursor")!), true);
  const devin = t.find((x) => x.id === "devin")!;
  assert.equal(detected(devin), false);
  mkdirSync(join(home, ".config", "devin"), { recursive: true });
  assert.equal(detected(devin), true);
});

test("claude-code target: ~/.claude.json config, detected via ~/.claude dir", async () => {
  const { targets, detected } = await import("../register");
  const t = targets(home);
  const cc = t.find((x) => x.id === "claude-code")!;
  assert.equal(cc.configPath, join(home, ".claude.json"));
  // ~/.claude.json lives directly in $HOME — detection must use detectPath,
  // not dirname(configPath), or every machine would count as "installed".
  assert.equal(detected(cc), false);
  mkdirSync(join(home, ".claude"), { recursive: true });
  assert.equal(detected(cc), true);
});

test("claude-desktop target: OS-aware config path + detected via parent dir", async () => {
  const { targets, detected } = await import("../register");
  const cdHome = mkdtempSync(join(tmpdir(), "ab-mcp-cd-"));
  const t = targets(cdHome);
  const cd = t.find((x) => x.id === "claude-desktop");
  if (process.platform === "darwin") {
    assert.ok(cd, "claude-desktop must be a target on darwin");
    assert.equal(
      cd!.configPath,
      join(cdHome, "Library", "Application Support", "Claude", "claude_desktop_config.json")
    );
    assert.equal(detected(cd!), false);
    mkdirSync(join(cdHome, "Library", "Application Support", "Claude"), { recursive: true });
    assert.equal(detected(cd!), true);
  } else if (process.platform === "linux") {
    assert.ok(cd, "claude-desktop must be a target on linux");
    assert.equal(
      cd!.configPath,
      join(cdHome, ".config", "Claude", "claude_desktop_config.json")
    );
  }
  // win32 deliberately not asserted: depends on APPDATA which may not be set in CI.
});

test("Devin registration writes only the new file and preserves existing servers", async () => {
  const { targets, register, unregister } = await import("../register");
  const h = mkdtempSync(join(tmpdir(), "ab-mcp-devin-"));
  mkdirSync(join(h, ".config", "devin"), { recursive: true });
  const devin = targets(h).find((x) => x.id === "devin")!;
  writeFileSync(devin.configPath, JSON.stringify({ mcpServers: { other: { command: "x" } } }));
  await register(devin, "/brain");
  const cfg = JSON.parse(readFileSync(devin.configPath, "utf8"));
  assert.ok(cfg.mcpServers.agentbrain);
  assert.ok(cfg.mcpServers.other);
  assert.equal(existsSync(join(h, ".codeium", "windsurf", "mcp_config.json")), false);
  await unregister(devin);
  assert.ok(JSON.parse(readFileSync(devin.configPath, "utf8")).mcpServers.other);
});

test("legacy Windsurf MCP entry is removal-only", async () => {
  const { targets, unregister } = await import("../register");
  const h = mkdtempSync(join(tmpdir(), "ab-mcp-legacy-"));
  const legacy = targets(h, true).find((x) => x.id === "windsurf-legacy")!;
  mkdirSync(join(h, ".codeium", "windsurf"), { recursive: true });
  writeFileSync(legacy.configPath, JSON.stringify({ mcpServers: { agentbrain: { command: "bun" }, other: { command: "x" } } }));
  assert.equal(await unregister(legacy), true);
  const cfg = JSON.parse(readFileSync(legacy.configPath, "utf8"));
  assert.equal("agentbrain" in cfg.mcpServers, false);
  assert.ok(cfg.mcpServers.other);
  assert.equal(targets(h).some((x) => x.id === "windsurf-legacy"), false);
});

test("register adds our entry, preserves others; unregister removes only ours", async () => {
  const { register, unregister } = await import("../register");
  const dir = mkdtempSync(join(tmpdir(), "ab-mcp-reg-"));
  const cursor = { id: "cursor", configPath: join(dir, "mcp.json") } as const;
  writeFileSync(cursor.configPath, JSON.stringify({ mcpServers: { other: { command: "x", args: [] } } }));
  await register(cursor as any, "/brain/alias");
  let cfg = JSON.parse(readFileSync(cursor.configPath, "utf8"));
  assert.deepEqual(cfg.mcpServers.agentbrain, { command: "bun", args: ["/brain/alias/system/addons/agentbrain-mcp/src/server.ts"] });
  assert.ok(cfg.mcpServers.other, "must preserve pre-existing servers");
  await register(cursor as any, "/brain/alias"); // idempotent
  cfg = JSON.parse(readFileSync(cursor.configPath, "utf8"));
  assert.equal(Object.keys(cfg.mcpServers).length, 2);
  await unregister(cursor as any);
  cfg = JSON.parse(readFileSync(cursor.configPath, "utf8"));
  assert.equal("agentbrain" in cfg.mcpServers, false);
  assert.ok(cfg.mcpServers.other, "unregister must leave other servers intact");
});

test("register creates config + parent dir when absent", async () => {
  const { register } = await import("../register");
  const fresh = { id: "cursor", configPath: join(home, "fresh", "mcp.json") };
  await register(fresh as any, "/b");
  assert.ok(existsSync(fresh.configPath));
});

test("register refuses to overwrite a malformed config (no data loss)", async () => {
  const { register } = await import("../register");
  const dir = mkdtempSync(join(tmpdir(), "ab-mcp-reg-"));
  const cursor = { id: "cursor", configPath: join(dir, "mcp.json") } as const;
  writeFileSync(cursor.configPath, "{ not valid json !!");
  await assert.rejects(() => register(cursor as any, "/b"), /malformed JSON/);
  assert.equal(readFileSync(cursor.configPath, "utf8"), "{ not valid json !!"); // untouched
});

test("unregister reports whether it removed anything", async () => {
  const { register, unregister } = await import("../register");
  const dir = mkdtempSync(join(tmpdir(), "ab-mcp-reg-"));
  const cursor = { id: "cursor", configPath: join(dir, "mcp.json") } as const;
  writeFileSync(cursor.configPath, JSON.stringify({ mcpServers: {} }));
  assert.equal(await unregister(cursor as any), false);  // nothing of ours present
  await register(cursor as any, "/b");
  assert.equal(await unregister(cursor as any), true);   // removed our entry
});

test("pi/gemini/kiro targets: verified config paths + install-marker detection", async () => {
  const { targets, detected } = await import("../register");
  const h = mkdtempSync(join(tmpdir(), "ab-mcp-more-"));
  const t = targets(h);

  const pi = t.find((x) => x.id === "pi")!;
  assert.equal(pi.configPath, join(h, ".pi", "agent", "mcp.json"));
  assert.equal(detected(pi), false);
  mkdirSync(join(h, ".pi"), { recursive: true });
  assert.equal(detected(pi), true); // detected via ~/.pi marker, before agent/mcp.json exists

  const gem = t.find((x) => x.id === "gemini")!;
  assert.equal(gem.configPath, join(h, ".gemini", "settings.json"));
  assert.equal(detected(gem), false);
  mkdirSync(join(h, ".gemini"), { recursive: true });
  assert.equal(detected(gem), true);

  const kiro = t.find((x) => x.id === "kiro")!;
  assert.equal(kiro.configPath, join(h, ".kiro", "settings", "mcp.json"));
  assert.equal(detected(kiro), false);
  mkdirSync(join(h, ".kiro"), { recursive: true });
  assert.equal(detected(kiro), true); // detected via ~/.kiro marker, before settings/ exists
});

test("register() preserves unrelated keys in a shared settings.json (gemini)", async () => {
  const { targets, register } = await import("../register");
  const h = mkdtempSync(join(tmpdir(), "ab-mcp-gem-"));
  mkdirSync(join(h, ".gemini"), { recursive: true });
  const p = join(h, ".gemini", "settings.json");
  writeFileSync(p, JSON.stringify({ theme: "Dark", selectedAuthType: "oauth" }));
  const gem = targets(h).find((x) => x.id === "gemini")!;
  await register(gem, join(h, "agentBrain"));
  const cfg = JSON.parse(readFileSync(p, "utf8"));
  assert.equal(cfg.theme, "Dark");
  assert.equal(cfg.selectedAuthType, "oauth");
  const keys = Object.keys(cfg.mcpServers ?? {});
  assert.equal(keys.length, 1);
  assert.ok(cfg.mcpServers[keys[0]].command, "registered server entry has a command");
});

// agentBrain runs inside WSL, so process.platform is "linux" and the win32 arm
// never runs for a Windows user: Windows Claude Desktop must be reached from WSL.
// No Windows here: a fake profile under a temp dir, plus stub cmd.exe and
// wslpath on PATH answering the way the real tools do. The Windows paths come
// from scripts/lib/windows.sh, the same helper the shell side uses.
test("WSL: Windows Claude Desktop (classic + Store) gets a wsl.exe entry, merged and backed up", async () => {
  const { targets, detected, register, unregister } = await import("../register");
  const root = mkdtempSync(join(tmpdir(), "ab-mcp-wsl-"));
  const c = join(root, "mnt", "c");
  const prof = join(c, "Users", "winuser");
  const bin = join(root, "bin");
  mkdirSync(bin, { recursive: true });
  mkdirSync(join(c, "Program Files"), { recursive: true });
  const classic = join(prof, "AppData", "Roaming", "Claude");
  const store = join(prof, "AppData", "Local", "Packages", "Claude_pzs8sxrjxfjjc", "LocalCache", "Roaming", "Claude");
  mkdirSync(classic, { recursive: true });
  mkdirSync(store, { recursive: true });
  // Notepad saves UTF-8 with a BOM; the merge must still read the file.
  writeFileSync(join(classic, "claude_desktop_config.json"), "\uFEFF" + JSON.stringify({ mcpServers: { other: { command: "x" } }, globalShortcut: "Ctrl+Space" }));
  writeFileSync(join(bin, "cmd.exe"),
    `#!/bin/sh\nfor a; do l="$a"; done\ncase "$l" in *USERPROFILE*) printf 'C:\\\\Users\\\\winuser\\r\\n' ;; *ProgramFiles*) printf 'C:\\\\Program Files\\r\\n' ;; esac\n`, { mode: 0o755 });
  writeFileSync(join(bin, "wslpath"),
    `#!/bin/sh\n[ "$1" = -u ] || exit 1\nr="\${2#C:\\\\}"\nprintf '%s/%s\\n' "${c}" "$(printf '%s' "$r" | tr '\\\\' '/')"\n`, { mode: 0o755 });
  const saved = { PATH: process.env.PATH, WSL: process.env.WSL_DISTRO_NAME, H: process.env.AGENTBRAIN_WIN_HOME, B: process.env.AGENTBRAIN_BUN };
  process.env.PATH = `${bin}:/usr/bin:/bin`;
  process.env.WSL_DISTRO_NAME = "Ubuntu";
  process.env.AGENTBRAIN_BUN = "/home/demo/.bun/bin/bun";
  delete process.env.AGENTBRAIN_WIN_HOME;
  try {
    const t = targets(mkdtempSync(join(tmpdir(), "ab-mcp-wslhome-")));
    const win = t.find((x) => x.id === "claude-desktop-windows");
    const msix = t.find((x) => x.id === "claude-desktop-windows-store");
    assert.ok(win, "Windows Claude Desktop must be a target from WSL");
    assert.ok(msix, "the Store (MSIX) build must be a target when its package dir exists");
    assert.equal(win!.configPath, join(classic, "claude_desktop_config.json"));
    assert.equal(msix!.configPath, join(store, "claude_desktop_config.json"));
    assert.equal(detected(win!), true);

    await register(win!, "/home/demo/agentBrain");
    const cfg = JSON.parse(readFileSync(win!.configPath, "utf8"));
    assert.deepEqual(cfg.mcpServers.agentbrain, {
      command: "wsl.exe",
      args: ["-d", "Ubuntu", "--exec", "/home/demo/.bun/bin/bun", "/home/demo/agentBrain/system/addons/agentbrain-mcp/src/server.ts"],
    });
    assert.ok(cfg.mcpServers.other, "other servers are kept");
    assert.equal(cfg.globalShortcut, "Ctrl+Space", "other settings are kept");
    const backups = readdirSync(classic).filter((f) => f.startsWith("claude_desktop_config.json.bak-"));
    assert.equal(backups.length, 1, "the file is backed up before the first write");
    assert.match(readFileSync(join(classic, backups[0]), "utf8"), /"other"/);

    await register(win!, "/home/demo/agentBrain"); // unchanged: no second backup
    assert.equal(readdirSync(classic).filter((f) => f.startsWith("claude_desktop_config.json.bak-")).length, 1);

    assert.equal(await unregister(win!), true);
    assert.ok(JSON.parse(readFileSync(win!.configPath, "utf8")).mcpServers.other);

    // Off WSL nothing Windows-side appears, even with the stubs on PATH.
    delete process.env.WSL_DISTRO_NAME;
    if (!/microsoft/i.test((() => { try { return readFileSync("/proc/version", "utf8"); } catch { return ""; } })())) {
      assert.equal(targets(root).some((x) => x.id.startsWith("claude-desktop-windows")), false);
    }
  } finally {
    process.env.PATH = saved.PATH;
    if (saved.WSL === undefined) delete process.env.WSL_DISTRO_NAME; else process.env.WSL_DISTRO_NAME = saved.WSL;
    if (saved.H !== undefined) process.env.AGENTBRAIN_WIN_HOME = saved.H;
    if (saved.B === undefined) delete process.env.AGENTBRAIN_BUN; else process.env.AGENTBRAIN_BUN = saved.B;
  }
});
